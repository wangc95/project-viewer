package com.projectviewer.parser;

import static com.projectviewer.parser.MppTaskWriter.Code.*;
import static org.junit.jupiter.api.Assertions.*;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

import com.projectviewer.parser.MppTaskWriter.Change;
import com.projectviewer.parser.MppTaskWriter.Code;
import com.projectviewer.parser.MppTaskWriter.Failure;
import java.io.ByteArrayInputStream;
import java.io.File;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.TimeUnit;
import java.util.stream.Stream;
import org.apache.poi.poifs.filesystem.POIFSFileSystem;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.function.Executable;
import org.junit.jupiter.api.io.TempDir;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.mpxj.ProjectFile;
import org.mpxj.Relation;
import org.mpxj.Task;

class MppTaskWriterTest {
    private static final Path FIXTURES = Path.of("../../test/fixtures/mpp").toAbsolutePath().normalize();
    private static final String ADD = """
            {"operation":"add", "name":"新建任务", "start":"2024-02-29", "finish":"2024-03-01", "progress":0}
            """;

    @TempDir Path temp;

    @Test void parsesResourceCrudContractAndRejectsAmbiguousBatches() throws Exception {
        var add = MppResourceChange.parse(new com.fasterxml.jackson.databind.ObjectMapper().readTree("""
                {"scope":"resource","operation":"add","uids":[],"name":"Worker","type":"work",
                 "group":"Team","maxUnits":100,"standardRate":120,"rateUnit":"h"}
                """));
        assertEquals(MppResourceChange.Operation.ADD, add.operation());
        assertEquals("Worker", add.name());
        assertEquals(1, MppResourceChange.rateFormat(add.rateUnit()));
        var edit = MppResourceChange.parse(new com.fasterxml.jackson.databind.ObjectMapper().readTree(
                "{\"scope\":\"resource\",\"operation\":\"edit\",\"uids\":[7,8],\"maxUnits\":75}"));
        assertEquals(List.of(7, 8), edit.uids());
        assertThrows(java.io.IOException.class, () -> MppResourceChange.parse(new com.fasterxml.jackson.databind.ObjectMapper().readTree(
                "{\"scope\":\"resource\",\"operation\":\"delete\",\"uids\":[7],\"name\":\"nope\"}")));
        assertThrows(java.io.IOException.class, () -> MppResourceChange.parse(new com.fasterxml.jackson.databind.ObjectMapper().readTree(
                "{\"scope\":\"resource\",\"operation\":\"edit\",\"uids\":[7,7],\"name\":\"x\"}")));
    }

    @Test void acceptsAddAndExplicitEmptyNoteButLeavesUnspecifiedEditFieldsAbsent() throws Exception {
        var add = change(ADD);
        assertEquals(LocalDate.of(2024, 2, 29), add.start());
        assertNull(add.uid());
        assertNull(add.notes());
        var edit = change("""
                {"operation":"edit", "uid":42, "notes":""}
                """);
        assertEquals(42, edit.uid());
        assertEquals("", edit.notes());
        assertNull(edit.start());
        assertNull(edit.finish());
        assertNull(edit.progress());
        assertNull(edit.name());
        var colorEdit = change("""
                {"operation":"edit", "uid":42, "fontColor":"#dc2626", "backgroundColor":"#fef3c7"}
                """);
        assertEquals("#DC2626", colorEdit.fontColor());
        assertEquals("#FEF3C7", colorEdit.backgroundColor());
        var colorClear = change("""
                {"operation":"edit", "uid":42, "fontColor":"", "backgroundColor":""}
                """);
        assertEquals("", colorClear.fontColor());
        assertEquals("", colorClear.backgroundColor());
        fails(MPP_WRITE_INVALID, () -> change("""
                {"operation":"edit", "uid":42, "fontColor":"red"}
                """));
        fails(MPP_WRITE_INVALID, () -> change("""
                {"operation":"edit", "uid":42, "backgroundColor":"#123"}
                """));
    }

    @ParameterizedTest
    @ValueSource(strings = {
        "{\"operation\":\"edit\",\"uid\":5,\"start\":\"2023-02-29\"}",
        "{\"operation\":\"edit\",\"uid\":5,\"start\":\"2024-2-29\"}",
        "{\"operation\":\"edit\",\"uid\":5,\"start\":\"0000-02-29\"}",
        "{\"operation\":\"edit\",\"uid\":5,\"start\":\"2024-01-01T08:00:00\"}",
        "{\"operation\":\"edit\",\"uid\":5,\"progress\":101}",
        "{\"operation\":\"edit\",\"uid\":5,\"progress\":5.0}",
        "{\"operation\":\"edit\",\"uid\":5,\"notes\":null}",
        "{\"operation\":\"edit\",\"uid\":5,\"name\":\"  \"}",
        "{\"operation\":\"edit\",\"uid\":5,\"name\":\"first\",\"name\":\"second\"}",
        "{\"operation\":\"edit\",\"uid\":5}",
        "{\"operation\":\"delete\",\"uid\":0}",
        "{\"operation\":\"delete\",\"uid\":2147483648}",
        "{\"operation\":\"delete\",\"uid\":5,\"name\":\"not allowed\"}",
        "{\"operation\":\"delete\",\"uid\":5,\"displayId\":5}",
        "{\"operation\":\"delete\",\"uid\":5}{}",
        "{\"operation\":\"add\"}"
    })
    void rejectsNonContractChanges(String payload) {
        fails(MPP_WRITE_INVALID, () -> change(payload));
    }

    @Test void retainsClockTimesChecksEffectiveOrderAndRequiresSameDayForMilestones() throws Exception {
        var project = new ProjectFile();
        Task task = project.addTask();
        task.setStart(LocalDateTime.of(2024, 1, 3, 9, 37, 12));
        task.setFinish(LocalDateTime.of(2024, 1, 5, 16, 45, 24));
        var startOnly = change("""
                {"operation":"edit", "uid":42, "start":"2024-01-04"}
                """);
        var schedule = MppTaskWriter.schedule(project, task, startOnly);
        assertEquals(LocalDateTime.of(2024, 1, 4, 9, 37, 12), schedule.start());
        assertNull(schedule.finish());
        fails(MPP_WRITE_INVALID, () -> MppTaskWriter.schedule(project, task, change("""
                {"operation":"edit", "uid":42, "start":"2024-01-06"}
                """)));
        task.setMilestone(true);
        task.setFinish(task.getStart());
        fails(MPP_WRITE_INVALID, () -> MppTaskWriter.schedule(project, task, startOnly));
        var milestone = MppTaskWriter.schedule(project, task, change("""
                {"operation":"edit", "uid":42, "start":"2024-02-29", "finish":"2024-02-29"}
                """));
        assertEquals(LocalDateTime.of(2024, 2, 29, 9, 37, 12), milestone.start());
        assertEquals(milestone.start(), milestone.finish());
        project.getProjectProperties().setDefaultStartTime(LocalTime.of(7, 30));
        project.getProjectProperties().setDefaultEndTime(LocalTime.of(15, 30));
        var add = MppTaskWriter.schedule(project, null, change(ADD));
        assertEquals(LocalDateTime.of(2024, 2, 29, 7, 30), add.start());
        assertEquals(LocalDateTime.of(2024, 3, 1, 15, 30), add.finish());
    }

    @Test void updatesOnlyChangedDurationUsingTaskCalendarAndLeavesMilestoneDurationAlone() throws Exception {
        var project = new ProjectFile();
        project.setDefaultCalendar(project.addDefaultBaseCalendar());
        Task task = project.addTask();
        task.setStart(LocalDateTime.of(2024, 2, 28, 8, 0));
        task.setFinish(LocalDateTime.of(2024, 2, 28, 17, 0));
        task.setDuration(org.mpxj.Duration.getInstance(1, org.mpxj.TimeUnit.DAYS));
        var same = new MppTaskWriter.Schedule(null, task.getFinish());
        assertNull(MppTaskWriter.durationDelta(project, task, same));
        var nextDay = new MppTaskWriter.Schedule(null, task.getFinish().plusDays(1));
        var delta = MppTaskWriter.durationDelta(project, task, nextDay);
        assertEquals(960.0, delta.minutes());
        assertFalse(delta.elapsed());
        assertTrue(delta.keepUnits());
        task.setMilestone(true);
        assertNull(MppTaskWriter.durationDelta(project, task, nextDay));
        var weekend = new MppTaskWriter.Schedule(LocalDateTime.of(2024, 3, 2, 8, 0),
                LocalDateTime.of(2024, 3, 2, 17, 0));
        var newTask = MppTaskWriter.durationDelta(project, null, weekend);
        assertEquals(540.0, newTask.minutes());
        assertTrue(newTask.elapsed());
    }

    @Test void targetsUniqueIdBlocksHiddenSuccessorAndAllowsLastRegularTask() throws Exception {
        var project = new ProjectFile();
        Task only = project.addTask();
        only.setID(42);
        only.setUniqueID(73);
        var delete = change("""
                {"operation":"delete", "uid":73}
                """);
        assertSame(only, MppTaskWriter.validateTarget(project, delete));
        fails(MPP_WRITE_TASK, () -> MppTaskWriter.validateTarget(project, change("""
                {"operation":"delete", "uid":42}
                """)));
        Task hidden = project.addTask(); // No name or dates: this successor would not be displayed in the app.
        hidden.addPredecessor(new Relation.Builder().predecessorTask(only));
        fails(MPP_WRITE_DELETE_BLOCKED, () -> MppTaskWriter.validateTarget(project, delete));
    }

    @Test void blocksSummarySchedulingAndChecksAllEmbeddedTasksForExternalLinks() throws Exception {
        var project = new ProjectFile();
        Task summary = project.addTask();
        summary.setUniqueID(73);
        summary.addTask();
        var delete = change("""
                {"operation":"delete", "uid":73}
                """);
        fails(MPP_WRITE_DELETE_BLOCKED, () -> MppTaskWriter.validateTarget(project, delete));
        fails(MPP_WRITE_TASK, () -> MppTaskWriter.validateTarget(project, change("""
                {"operation":"edit", "uid":73, "progress":50}
                """)));
        assertSame(summary, MppTaskWriter.validateTarget(project, change("""
                {"operation":"edit", "uid":73, "name":"New heading", "notes":"New note"}
                """)));
        Task hidden = project.addTask();
        hidden.setSubprojectTasksUniqueIDOffset(100);
        fails(MPP_WRITE_UNSUPPORTED, () -> MppTaskWriter.checkNoExternalProjects(project, MPP_WRITE_UNSUPPORTED));
        hidden.setSubprojectTasksUniqueIDOffset(0);
        hidden.setExternalTask(true);
        fails(MPP_WRITE_DELETE_BLOCKED, () -> MppTaskWriter.checkNoExternalProjects(project, MPP_WRITE_DELETE_BLOCKED));
        hidden.setExternalTask(false);
        project.getProjectProperties().setResourcePoolFile("external resource pool.mpp");
        fails(MPP_WRITE_UNSUPPORTED, () -> MppTaskWriter.checkNoExternalProjects(project, MPP_WRITE_UNSUPPORTED));
        project.getProjectProperties().setResourcePoolFile(null);
        MppTaskWriter.checkNoExternalProjects(project, MPP_WRITE_UNSUPPORTED);
        project.addIgnoredError(new java.io.IOException());
        fails(MPP_WRITE_UNSUPPORTED, () -> MppTaskWriter.checkNoExternalProjects(project, MPP_WRITE_UNSUPPORTED));
    }

    @Test void escapesUnicodeAndLiteralRtfSyntaxInPlainNotes() {
        String input = "中文 {note}\\literal\nnext\tcolumn";
        String roundTrip = new org.mpxj.RtfNotes(MppTaskWriter.rtf(input)).toString();
        assertEquals(input, roundTrip.replace("\r\n", "\n"));
    }

    @Test void cliFailsClosedWithoutSdkAndReportsOnlyFixedCodes() throws Exception {
        Path modern = FIXTURES.resolve("project2019.mpp");
        Path old = FIXTURES.resolve("project2000.mpp");
        Path protectedMpp = FIXTURES.resolve("password.mpp");
        Path license = temp.resolve("private license filename.lic");
        failedCli(MPP_WRITE_SDK, null, "probe", modern, license);
        failedCli(MPP_WRITE_UNSUPPORTED, null, "probe", old, license);
        failedCli(MPP_WRITE_PROTECTED, null, "probe", protectedMpp, license);
        Path invalid = Files.writeString(temp.resolve("private payload.json"), "{private project information}");
        Path output = temp.resolve("output.mpp");
        failedCli(MPP_WRITE_INVALID, null, "prepare", modern, invalid, output, license);
        Path valid = writeChange("add", ADD);
        failedCli(MPP_WRITE_SDK, null, "prepare", modern, valid, output, license);
        assertFalse(Files.exists(output));
        failedCli(MPP_WRITE_DELETE_BLOCKED, null, "prepare", FIXTURES.resolve("resources.mpp"),
                writeChange("delete", "{\"operation\":\"delete\",\"uid\":2}"), output, license);
        assertFalse(Files.exists(output));
    }

    @Test void cliNeverTouchesAnExistingOutputOrInput() throws Exception {
        Path source = Files.copy(FIXTURES.resolve("project2019.mpp"), temp.resolve("snapshot.mpp"));
        byte[] before = Files.readAllBytes(source);
        Path requested = writeChange("add", ADD);
        Path existing = Files.writeString(temp.resolve("already there.mpp"), "sentinel");
        Path license = temp.resolve("license.lic");
        failedCli(MPP_WRITE_INVALID, null, "prepare", source, requested, source, license);
        failedCli(MPP_WRITE_INVALID, null, "prepare", source, requested, existing, license);
        assertArrayEquals(before, Files.readAllBytes(source));
        assertEquals("sentinel", Files.readString(existing));
    }

    @Test void cliRejectsWriteReservedModernFileEvenIfReaderCanOpenIt() throws Exception {
        Path source = FIXTURES.resolve("project2019.mpp");
        Path writeReserved = temp.resolve("writeReserved.mpp");
        // Add only the write-reservation flag to a disposable fixture copy; no passwords or SDK are needed.
        try (var input = Files.newInputStream(source); var compound = new POIFSFileSystem(input)) {
            byte[] data;
            try (var props = compound.getRoot().createDocumentInputStream("Props14")) { data = props.readAllBytes(); }
            var bytes = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN);
            int count = Short.toUnsignedInt(bytes.getShort(12));
            bytes.position(16);
            boolean flagFound = false;
            for (int i = 0; i < count; i++) {
                int length = bytes.getInt();
                int key = bytes.getInt();
                bytes.getInt();
                if (key == 893386752) {
                    bytes.put(bytes.position(), (byte) 2);
                    flagFound = true;
                    break;
                }
                bytes.position(bytes.position() + length + (length & 1));
            }
            assertTrue(flagFound);
            compound.getRoot().createOrUpdateDocument("Props14", new ByteArrayInputStream(data));
            try (var output = Files.newOutputStream(writeReserved)) { compound.writeFilesystem(output); }
        }
        assertFalse(MppParser.readProject(writeReserved).getTasks().isEmpty());
        failedCli(MPP_WRITE_PROTECTED, null, "probe", writeReserved, temp.resolve("license.lic"));
    }

    @Test void cliRejectsOversizedInputsWithoutAspose() throws Exception {
        Path largeMpp = temp.resolve("large.mpp");
        try (var file = Files.newByteChannel(largeMpp, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE)) {
            file.position(200L * 1024 * 1024);
            file.write(ByteBuffer.wrap(new byte[]{0}));
        }
        failedCli(MPP_RESOURCE_LIMIT, null, "probe", largeMpp, temp.resolve("license.lic"));
        Path largeChange = Files.write(temp.resolve("large.json"), new byte[1024 * 1024 + 1]);
        fails(MPP_RESOURCE_LIMIT, () -> MppTaskWriter.readChange(largeChange));
    }

    @Test void licensedAddEditDeleteRoundTrip() throws Exception {
        String jar = System.getenv("PROJECTVIEWER_ASPOSE_JAR");
        String license = System.getenv("PROJECTVIEWER_ASPOSE_LICENSE");
        assumeTrue(jar != null && !jar.isBlank() && license != null && !license.isBlank(),
                "Set PROJECTVIEWER_ASPOSE_JAR and PROJECTVIEWER_ASPOSE_LICENSE to exercise binary writes");
        Path sdk = Path.of(jar).toAbsolutePath();
        Path key = Path.of(license).toAbsolutePath();
        Path snapshot = Files.copy(FIXTURES.resolve("resources.mpp"), temp.resolve("input snapshot.mpp"));
        byte[] originalBytes = Files.readAllBytes(snapshot);
        var original = MppParser.readProject(snapshot);
        var probe = cli(sdk, "probe", snapshot, key);
        assertEquals(0, probe.exit(), probe.stderr());
        assertEquals("", probe.stdout());
        assertEquals("", probe.stderr());

        Path add = temp.resolve("added.mpp");
        int uid = successfulPrepare(sdk, snapshot, "add", ADD, add, key);
        ProjectFile added = MppParser.readProject(add);
        assertEquals(original.getTasks().size() + 1, added.getTasks().size());
        assertNull(original.getTaskByUniqueID(uid));
        Task task = added.getTaskByUniqueID(uid);
        assertNotNull(task);
        assertEquals("新建任务", task.getName());
        assertEquals(1, task.getOutlineLevel());
        assertFalse(task.getSummary());
        assertFalse(task.getMilestone());
        assertEquals(LocalDate.of(2024, 2, 29), task.getStart().toLocalDate());
        assertEquals(LocalDate.of(2024, 3, 1), task.getFinish().toLocalDate());
        for (var assignment : original.getResourceAssignments()) {
            var reopened = added.getResourceAssignments().getByUniqueID(assignment.getUniqueID());
            assertNotNull(reopened);
            assertEquals(assignment.getResume(), reopened.getResume());
            assertEquals(assignment.getStop(), reopened.getStop());
        }

        Path edit = temp.resolve("edited.mpp");
        assertEquals(uid, successfulPrepare(sdk, add, "edit", """
                {"operation":"edit", "uid":%d, "start":"2024-02-28", "progress":25, "notes":"中文 {note}\\nnext"}
                """.formatted(uid), edit, key));
        Task edited = MppParser.readProject(edit).getTaskByUniqueID(uid);
        assertEquals("中文 {note}\nnext", edited.getNotes().replace("\r\n", "\n"));
        assertEquals(25, edited.getPercentageComplete().intValue());
        assertEquals(task.getStart().withDayOfMonth(28), edited.getStart());
        assertEquals(task.getFinish(), edited.getFinish());
        assertEquals(task.getName(), edited.getName());

        Path delete = temp.resolve("deleted.mpp");
        assertEquals(uid, successfulPrepare(sdk, edit, "delete", """
                {"operation":"delete", "uid":%d}
                """.formatted(uid), delete, key));
        var deleted = MppParser.readProject(delete);
        assertNull(deleted.getTaskByUniqueID(uid));
        assertEquals(original.getTasks().size(), deleted.getTasks().size());
        assertEquals(original.getRelations().size(), deleted.getRelations().size());
        assertEquals(original.getResourceAssignments().size(), deleted.getResourceAssignments().size());
        for (Task old : original.getTasks()) {
            Task taskAfter = deleted.getTaskByUniqueID(old.getUniqueID());
            assertNotNull(taskAfter);
            if (old.getUniqueID() == 0) continue;
            assertEquals(old.getName(), taskAfter.getName());
            assertEquals(old.getStart(), taskAfter.getStart());
            assertEquals(old.getFinish(), taskAfter.getFinish());
            assertEquals(old.getBaselineStart(), taskAfter.getBaselineStart());
            assertEquals(old.getBaselineFinish(), taskAfter.getBaselineFinish());
        }
        assertArrayEquals(originalBytes, Files.readAllBytes(snapshot));
    }

    private Path writeChange(String name, String value) throws Exception {
        return Files.writeString(temp.resolve(name + ".json"), value);
    }

    private Change change(String value) throws Exception {
        return MppTaskWriter.readChange(writeChange("change", value));
    }

    private static void fails(Code code, Executable action) {
        assertEquals(code, assertThrows(Failure.class, action).code);
    }

    private int successfulPrepare(Path sdk, Path input, String name, String value, Path output, Path key) throws Exception {
        var result = cli(sdk, "prepare", input, writeChange(name, value), output, key);
        assertEquals(0, result.exit(), result.stderr());
        assertEquals("", result.stderr());
        var uid = java.util.regex.Pattern.compile("\\{\"uid\":([1-9][0-9]*)}\\R").matcher(result.stdout());
        assertTrue(uid.matches(), "expected only a positive UID on stdout");
        return Integer.parseInt(uid.group(1));
    }

    private void failedCli(Code expected, Path sdk, Object... args) throws Exception {
        var result = cli(sdk, args);
        assertNotEquals(0, result.exit());
        assertEquals("", result.stdout());
        assertEquals(expected + System.lineSeparator(), result.stderr());
    }

    private CliResult cli(Path sdk, Object... args) throws Exception {
        boolean windows = File.separatorChar == '\\';
        String java = Path.of(System.getProperty("java.home"), "bin", windows ? "java.exe" : "java").toString();
        String classpath = System.getProperty("surefire.test.class.path", System.getProperty("java.class.path"));
        if (sdk != null) classpath += File.pathSeparator + sdk;
        var command = new ArrayList<>(List.of(java, "-Xmx512m", "-Djava.awt.headless=true",
                "-Duser.timezone=Pacific/Auckland", "-cp", classpath, MppTaskWriter.class.getName()));
        Stream.of(args).map(Object::toString).forEach(command::add);
        Path stdout = temp.resolve("stdout");
        Path stderr = temp.resolve("stderr");
        var builder = new ProcessBuilder(command).redirectOutput(stdout.toFile()).redirectError(stderr.toFile());
        for (String env : List.of("JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS")) builder.environment().remove(env);
        Process process = builder.start();
        try {
            assertTrue(process.waitFor(60, TimeUnit.SECONDS), "writer process timed out");
            return new CliResult(process.exitValue(), Files.readString(stdout, StandardCharsets.UTF_8),
                    Files.readString(stderr, StandardCharsets.UTF_8));
        } finally {
            if (process.isAlive()) process.destroyForcibly();
        }
    }

    private record CliResult(int exit, String stdout, String stderr) { }
}
