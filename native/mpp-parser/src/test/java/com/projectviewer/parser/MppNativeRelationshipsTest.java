package com.projectviewer.parser;

import static org.junit.jupiter.api.Assertions.*;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Objects;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.mpxj.ProjectFile;
import org.mpxj.Relation;
import org.mpxj.RelationType;
import org.mpxj.TimeUnit;

class MppNativeRelationshipsTest {
    private static final Path FIXTURES = Path.of("../../test/fixtures/mpp").toAbsolutePath().normalize();
    private static final ObjectMapper JSON = new ObjectMapper();

    @TempDir Path temp;

    @Test void lagEncodingUsesSignedMppTicksAndRejectsUnrepresentableInputsWithoutSdk() throws Exception {
        ProjectFile project = new ProjectFile();
        var props = project.getProjectProperties();
        props.setMinutesPerDay(420);
        props.setMinutesPerWeek(1680);
        props.setDaysPerMonth(22);
        assertEquals(-1050, MppNativeRelationships.lagTicks(-0.25, TimeUnit.DAYS, project));
        assertEquals(-8400, MppNativeRelationships.lagTicks(-0.5, TimeUnit.WEEKS, project));
        assertEquals(23100, MppNativeRelationships.lagTicks(0.25, TimeUnit.MONTHS, project));
        assertEquals(-7200, MppNativeRelationships.lagTicks(-0.5, TimeUnit.ELAPSED_DAYS, project));
        assertEquals(-125, MppNativeRelationships.lagTicks(-125, TimeUnit.ELAPSED_PERCENT, project));
        assertEquals(Integer.MIN_VALUE, MppNativeRelationships.lagTicks(-214748364.8, TimeUnit.MINUTES, project));
        assertThrows(MppTaskWriter.Failure.class, () -> MppNativeRelationships.lagTicks(-0.1, TimeUnit.MINUTES, project));
        assertThrows(MppTaskWriter.Failure.class, () -> MppNativeRelationships.lagTicks(-1, TimeUnit.PERCENT, project));
        assertThrows(MppTaskWriter.Failure.class, () -> MppNativeRelationships.lagTicks(0.5, TimeUnit.PERCENT, project));
        assertThrows(MppTaskWriter.Failure.class, () -> MppNativeRelationships.lagTicks(1, TimeUnit.YEARS, project));
        assertThrows(MppTaskWriter.Failure.class, () -> MppNativeRelationships.lagTicks(214748364.8, TimeUnit.MINUTES, project));
    }

    @Test void changesAssignmentsByUidWithoutReschedulingRetainedAssignments() throws Exception {
        Path input = copy("resources");
        ProjectFile original = MppParser.readProject(input);
        Stage first = stage(input, "add", """
            {"operation":"edit","uid":2,"resources":[{"uid":1},{"uid":2},{"uid":3},{"uid":4}]}
            """);
        var assignments = first.project().getTaskByUniqueID(2).getResourceAssignments();
        assertEquals(List.of(1, 2, 3, 4), assignments.stream().map(a -> a.getResourceUniqueID()).sorted().toList());
        var added = assignments.stream().filter(a -> Objects.equals(4, a.getResourceUniqueID())).findFirst().orElseThrow();
        assertNull(original.getResourceAssignments().getByUniqueID(added.getUniqueID()));
        assertTrue(added.getUniqueID() > 0);
        assertNotNull(added.getStart());
        assertNotNull(added.getFinish());
        assertEquals(added.getStart(), added.getStop());
        assertEquals(added.getStart(), added.getResume());
        assertFalse(MppTaskOptions.hasHistory(added));
        for (var a : original.getTaskByUniqueID(2).getResourceAssignments()) {
            var kept = first.project().getResourceAssignments().getByUniqueID(a.getUniqueID());
            assertNotNull(kept);
            assertEquals(a.getResourceUniqueID(), kept.getResourceUniqueID());
            assertEquals(a.getStart(), kept.getStart());
            assertEquals(a.getFinish(), kept.getFinish());
            assertEquals(a.getWork(), kept.getWork());
            assertEquals(a.getRawTimephasedRemainingRegularWork(), kept.getRawTimephasedRemainingRegularWork());
        }
        Stage removed = stage(first.file(), "remove", """
            {"operation":"edit","uid":2,"resources":[{"uid":1},{"uid":2},{"uid":3}]}
            """);
        assertNull(removed.project().getResourceAssignments().getByUniqueID(added.getUniqueID()));
        assertNotNull(removed.project().getResourceByUniqueID(4));
        assertEquals(original.getTaskByUniqueID(2).getStart(), removed.project().getTaskByUniqueID(2).getStart());
        assertEquals(original.getTaskByUniqueID(2).getFinish(), removed.project().getTaskByUniqueID(2).getFinish());
    }

    @Test void preservesOmittedSignedLagWhileEditingTypeAndAddingAndRemovingLinks() throws Exception {
        Path input = copy("resources");
        Stage first = stage(input, "links", """
            {"operation":"edit","uid":3,"predecessors":[
                {"uid":2,"type":"START_START","lag":-0.5,"lagUnit":"ELAPSED_DAYS"},
                {"uid":4,"type":"START_FINISH","lag":-125,"lagUnit":"ELAPSED_PERCENT"}]}
            """);
        assertLag(first.project(), 2, RelationType.START_START, -0.5, TimeUnit.ELAPSED_DAYS);
        assertLag(first.project(), 4, RelationType.START_FINISH, -125, TimeUnit.ELAPSED_PERCENT);
        Stage second = stage(first.file(), "type-only", """
            {"operation":"edit","uid":3,"predecessors":[{"uid":4,"type":"FINISH_FINISH"}]}
            """);
        assertEquals(1, second.project().getTaskByUniqueID(3).getPredecessors().size());
        assertLag(second.project(), 4, RelationType.FINISH_FINISH, -125, TimeUnit.ELAPSED_PERCENT);
    }

    private static void assertLag(ProjectFile project, int predecessor, RelationType type, double amount, TimeUnit unit) {
        Relation relation = project.getTaskByUniqueID(3).getPredecessors().stream()
                .filter(link -> link.getPredecessorTask().getUniqueID() == predecessor).findFirst().orElseThrow();
        assertEquals(type, relation.getType());
        assertEquals(amount, relation.getLag().getDuration());
        assertEquals(unit, relation.getLag().getUnits());
    }

    private Path copy(String name) throws Exception {
        return Files.copy(FIXTURES.resolve(name + ".mpp"), temp.resolve("source.mpp"));
    }

    private Stage stage(Path input, String label, String json) throws Exception {
        String jar = System.getenv("PROJECTVIEWER_ASPOSE_JAR"), license = System.getenv("PROJECTVIEWER_ASPOSE_LICENSE");
        assumeTrue(jar != null && !jar.isBlank() && license != null && !license.isBlank(), "Requires opt-in licensed SDK");
        Path request = Files.writeString(temp.resolve(label + ".json"), json);
        Path output = temp.resolve(label + ".mpp"), stdout = temp.resolve(label + ".out"), stderr = temp.resolve(label + ".err");
        String javaExecutable = Path.of(System.getProperty("java.home"), "bin", File.separatorChar == '\\' ? "java.exe" : "java").toString();
        String classpath = System.getProperty("surefire.test.class.path", System.getProperty("java.class.path"));
        var builder = new ProcessBuilder(javaExecutable, "-Xmx512m", "-Djava.awt.headless=true", "-cp", classpath + File.pathSeparator + jar,
                MppTaskWriter.class.getName(), "prepare", input.toString(), request.toString(), output.toString(), license)
                .redirectOutput(stdout.toFile()).redirectError(stderr.toFile());
        for (String key : List.of("JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS")) builder.environment().remove(key);
        Process process = builder.start();
        try {
            assertTrue(process.waitFor(60, java.util.concurrent.TimeUnit.SECONDS), "writer timed out");
            assertEquals(0, process.exitValue(), Files.readString(stderr)::strip);
        } finally {
            if (process.isAlive()) process.destroyForcibly();
        }
        int uid = JSON.readTree(Files.readString(stdout)).path("uid").asInt();
        MppReadbackGuard.verify(input, output, request, uid, temp.resolve(label + ".result.json"));
        return new Stage(output, MppParser.readProject(output));
    }

    private record Stage(Path file, ProjectFile project) { }
}
