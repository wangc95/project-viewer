package com.projectviewer.parser;

import static org.junit.jupiter.api.Assertions.*;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.LocalDate;
import java.util.List;
import java.util.concurrent.TimeUnit;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.mpxj.ProjectFile;
import org.mpxj.ResourceAssignment;
import org.mpxj.Task;

class MppNativeOutlineTest {
    private static final Path FIXTURES = Path.of("../../test/fixtures/mpp").toAbsolutePath().normalize();

    @TempDir Path temp;
    private String sdk, license;

    @BeforeEach void requireLicensedSdk() {
        sdk = System.getenv("PROJECTVIEWER_ASPOSE_JAR");
        license = System.getenv("PROJECTVIEWER_ASPOSE_LICENSE");
        assumeTrue(sdk != null && !sdk.isBlank() && license != null && !license.isBlank(),
                "Requires the opt-in licensed local SDK");
    }

    @Test void movesTheSameAssignedLeafUnderANewSummary() throws Exception {
        Path input = copyFixture("resources");
        ProjectFile before = MppParser.readProject(input);
        Task leaf = before.getTaskByUniqueID(2);
        var assignments = leaf.getResourceAssignments();
        assertTrue(assignments.stream().anyMatch(a -> a.getResourceUniqueID() != null && a.getResourceUniqueID() > 0));
        assertFalse(before.getRelations().isEmpty());

        Stage stage = prepare(input, "stage-existing", """
                {"operation":"add","kind":"summary","name":"New stage","childUid":2}
                """);
        ProjectFile after = stage.project();
        Task summary = after.getTaskByUniqueID(stage.uid());
        Task moved = after.getTaskByUniqueID(2);
        assertTrue(summary.getSummary());
        assertTrue(summary.getActive());
        assertTrue(moved.getActive());
        assertEquals(List.of(2), children(summary));
        assertEquals(List.of(3, 4, stage.uid()), children(after.getTaskByUniqueID(0)));
        assertEquals(before.getTasks().size() + 1, after.getTasks().size());
        assertScheduleAndBaseline(leaf, moved);
        assertEquals(leaf.getName(), moved.getName());
        assertEquals(leaf.getNotes(), moved.getNotes());
        assertEquals(leaf.getStart(), summary.getStart());
        assertEquals(leaf.getFinish(), summary.getFinish());
        assertEquals(leaf.getPercentageComplete(), summary.getPercentageComplete());
        assertEquals(before.getRelations().size(), after.getRelations().size());
        for (ResourceAssignment a : assignments) {
            ResourceAssignment b = after.getResourceAssignments().getByUniqueID(a.getUniqueID());
            assertNotNull(b);
            assertEquals(2, b.getTaskUniqueID());
            assertEquals(a.getResourceUniqueID(), b.getResourceUniqueID());
            assertEquals(a.getStart(), b.getStart());
            assertEquals(a.getFinish(), b.getFinish());
            assertEquals(a.getWork(), b.getWork());
            assertEquals(a.getBaselineStart(), b.getBaselineStart());
            assertEquals(a.getBaselineFinish(), b.getBaselineFinish());
        }
    }

    @Test void appendsUnderNestedSummaryOrRootWithoutReorderingSiblings() throws Exception {
        Path input = copyFixture("baseline");
        ProjectFile before = MppParser.readProject(input);
        ProjectFile nested = prepare(input, "nested", """
                {"operation":"edit","uid":2,"parentUid":9}
                """).project();
        assertEquals(List.of(10, 11, 2), children(nested.getTaskByUniqueID(9)));
        assertEquals(List.of(3, 4, 7, 6, 5), children(nested.getTaskByUniqueID(1)));
        assertEquals(9, nested.getTaskByUniqueID(2).getParentTaskUniqueID());
        assertEquals(3, nested.getTaskByUniqueID(2).getOutlineLevel());
        assertScheduleAndBaseline(before.getTaskByUniqueID(2), nested.getTaskByUniqueID(2));
        assertScheduleAndBaseline(before.getTaskByUniqueID(12), nested.getTaskByUniqueID(12));
        assertEquals(nested.getTaskByUniqueID(7).getStart(), nested.getTaskByUniqueID(1).getStart());
        assertEquals(nested.getTaskByUniqueID(2).getFinish(), nested.getTaskByUniqueID(9).getFinish());
        assertEquals(60, nested.getTaskByUniqueID(9).getPercentageComplete().intValue());
        assertEquals(50, nested.getTaskByUniqueID(8).getPercentageComplete().intValue());
        assertEquals(50, nested.getTaskByUniqueID(1).getPercentageComplete().intValue());

        ProjectFile root = prepare(input, "root", """
                {"operation":"edit","uid":14,"parentUid":0}
                """).project();
        assertEquals(List.of(1, 8, 14), children(root.getTaskByUniqueID(0)));
        assertEquals(1, root.getTaskByUniqueID(14).getOutlineLevel());
        Task demoted = root.getTaskByUniqueID(13);
        assertFalse(demoted.getSummary());
        assertTrue(demoted.getChildTasks().isEmpty());
        assertScheduleAndBaseline(before.getTaskByUniqueID(13), demoted);
        assertScheduleAndBaseline(before.getTaskByUniqueID(14), root.getTaskByUniqueID(14));
    }

    @Test void addsAnActualFirstChildAndRollsUpOnlyAffectedSummaries() throws Exception {
        Path input = copyFixture("baseline");
        ProjectFile before = MppParser.readProject(input);
        Stage nested = prepare(input, "nested-new-leaf", """
                {"operation":"add","parentUid":9,"name":"New nested leaf","start":"2024-03-11",
                 "finish":"2024-03-12","progress":40}
                """);
        assertEquals(List.of(10, 11, nested.uid()), children(nested.project().getTaskByUniqueID(9)));
        Task ancestor = nested.project().getTaskByUniqueID(8);
        assertEquals(LocalDate.of(2024, 3, 12), ancestor.getFinish().toLocalDate());
        assertEquals(16, ancestor.getPercentageComplete().intValue());
        assertScheduleAndBaseline(before.getTaskByUniqueID(1), nested.project().getTaskByUniqueID(1));

        Stage stage = prepare(input, "stage-new", """
                {"operation":"add","kind":"summary","name":"New stage",
                 "child":{"operation":"add","name":"First task","start":"2024-03-11","finish":"2024-03-12","progress":40}}
                """);
        ProjectFile after = stage.project();
        Task summary = after.getTaskByUniqueID(stage.uid());
        assertTrue(summary.getSummary());
        assertEquals(List.of(1, 8, stage.uid()), children(after.getTaskByUniqueID(0)));
        assertEquals(1, summary.getChildTasks().size());
        Task child = summary.getChildTasks().get(0);
        assertEquals("First task", child.getName());
        assertEquals(stage.uid(), child.getParentTaskUniqueID());
        assertEquals(before.getTasks().size() + 2, after.getTasks().size());
        assertEquals(LocalDate.of(2024, 3, 11), summary.getStart().toLocalDate());
        assertEquals(LocalDate.of(2024, 3, 12), summary.getFinish().toLocalDate());
        var properties = after.getProjectProperties();
        assertEquals(child.getDuration().convertUnits(org.mpxj.TimeUnit.MINUTES, properties),
                summary.getDuration().convertUnits(org.mpxj.TimeUnit.MINUTES, properties));
        assertEquals(40, summary.getPercentageComplete().intValue());
        assertEquals(summary.getFinish(), after.getTaskByUniqueID(0).getFinish());
        assertEquals(before.getProjectProperties().getFinishDate(), after.getProjectProperties().getFinishDate());
        assertScheduleAndBaseline(before.getTaskByUniqueID(1), after.getTaskByUniqueID(1));
    }

    @Test void usesOriginalEffectiveDatesWhenTheSdkLoadsManualFieldsAsUnset() throws Exception {
        Path input = copyFixture("project2019");
        ProjectFile before = MppParser.readProject(input);
        Stage stage = prepare(input, "stage-manual", """
                {"operation":"add","kind":"summary","name":"Manual stage","childUid":1}
                """);
        Task original = before.getTaskByUniqueID(1), moved = stage.project().getTaskByUniqueID(1);
        Task summary = stage.project().getTaskByUniqueID(stage.uid());
        assertEquals(List.of(1), children(summary));
        assertEquals(original.getStart(), summary.getStart());
        assertEquals(original.getFinish(), summary.getFinish());
        assertEquals(original.getDuration(), summary.getDuration());
        assertScheduleAndBaseline(original, moved);
        assertEquals(original.getTaskMode(), moved.getTaskMode());
        assertEquals(original.getStartText(), moved.getStartText());
        assertEquals(original.getFinishText(), moved.getFinishText());
        assertEquals(original.getDurationText(), moved.getDurationText());
        assertScheduleAndBaseline(before.getTaskByUniqueID(2), stage.project().getTaskByUniqueID(2));
    }

    private static void assertScheduleAndBaseline(Task original, Task staged) {
        assertEquals(original.getStart(), staged.getStart());
        assertEquals(original.getFinish(), staged.getFinish());
        assertEquals(original.getDuration(), staged.getDuration());
        assertEquals(original.getPercentageComplete(), staged.getPercentageComplete());
        assertEquals(original.getBaselineStart(), staged.getBaselineStart());
        assertEquals(original.getBaselineFinish(), staged.getBaselineFinish());
    }

    private static List<Integer> children(Task task) {
        return task.getChildTasks().stream().map(Task::getUniqueID).toList();
    }

    private Path copyFixture(String name) throws Exception {
        return Files.copy(FIXTURES.resolve(name + ".mpp"), temp.resolve("fixture.mpp"));
    }

    private Stage prepare(Path input, String name, String request) throws Exception {
        Path change = Files.writeString(temp.resolve(name + ".json"), request);
        Path staged = temp.resolve(name + ".mpp"), stdout = temp.resolve("stdout"), stderr = temp.resolve("stderr");
        String java = Path.of(System.getProperty("java.home"), "bin", File.separatorChar == '\\' ? "java.exe" : "java")
                .toString();
        String classpath = System.getProperty("surefire.test.class.path", System.getProperty("java.class.path"));
        var builder = new ProcessBuilder(java, "-Xmx512m", "-Djava.awt.headless=true", "-cp", classpath + File.pathSeparator + sdk,
                MppTaskWriter.class.getName(), "prepare", input.toString(), change.toString(), staged.toString(), license)
                .redirectOutput(stdout.toFile()).redirectError(stderr.toFile());
        for (String key : List.of("JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS")) builder.environment().remove(key);
        Process process = builder.start();
        try {
            assertTrue(process.waitFor(60, TimeUnit.SECONDS), "writer timed out");
            // The writer returns only a sanitized error code; don't include native exception/credential paths.
            assertEquals(0, process.exitValue(), Files.readString(stderr)::strip);
        } finally {
            if (process.isAlive()) process.destroyForcibly();
        }
        int uid = new ObjectMapper().readTree(Files.readString(stdout)).path("uid").asInt();
        assertTrue(uid > 0);
        try {
            MppReadbackGuard.verify(input, staged, change, uid, temp.resolve(name + "-checked.json"));
        } catch (Exception error) {
            fail(MppReadbackGuard.diagnostic(error));
        }
        return new Stage(uid, MppParser.readProject(staged));
    }

    private record Stage(int uid, ProjectFile project) { }
}
