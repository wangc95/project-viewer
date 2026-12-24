package com.projectviewer.parser;

import static org.junit.jupiter.api.Assertions.*;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

class MppParserTest {
    private static final Path FIXTURES = Path.of("../../test/fixtures/mpp");
    @SuppressWarnings("unchecked")
    private static List<Map<String, Object>> tasks(String name) throws Exception {
        return (List<Map<String, Object>>) MppParser.parse(FIXTURES.resolve(name)).get("tasks");
    }
    @Test void readsOldAndModernBinaryFiles() throws Exception {
        assertEquals(30, tasks("project2000.mpp").size());
        assertEquals(30, tasks("project2019.mpp").size());
        assertEquals("Text1", tasks("project2019.mpp").get(0).get("name"));
    }
    @Test void readsResourcesAndPredecessors() throws Exception {
        var tasks = tasks("resources.mpp");
        assertTrue(tasks.get(0).get("resource").toString().contains("Wade Golden"));
        assertEquals(6.0, tasks.get(0).get("durationDays"));
        assertFalse(((List<?>) tasks.get(1).get("dependencies")).isEmpty());
    }
    @Test void retainsHierarchyProgressAndSavedBaseline() throws Exception {
        var tasks = tasks("baseline.mpp");
        assertEquals(14, tasks.size());
        assertInstanceOf(Integer.class, tasks.get(0).get("uid"));
        assertEquals(true, tasks.get(0).get("summary"));
        assertEquals(2, tasks.get(1).get("level"));
        assertEquals(100, tasks.get(1).get("progress"));
        assertNotNull(tasks.get(1).get("baselineStart"));
    }
    @Test @SuppressWarnings("unchecked") void retainsResourceMetricsAndOnlySavedTimephasedWork() throws Exception {
        var project = new org.mpxj.ProjectFile();
        project.setDefaultCalendar(project.addDefaultBaseCalendar());
        var resource = project.addResource();
        resource.setName("Engineer");
        resource.setType(org.mpxj.ResourceType.WORK);
        var from = java.time.LocalDateTime.of(2020, 1, 1, 0, 0);
        var to = java.time.LocalDateTime.of(2030, 1, 1, 0, 0);
        resource.getAvailability().add(new org.mpxj.Availability(from, to, 50.0));
        var rates = new org.mpxj.CostRateTable();
        rates.add(new org.mpxj.CostRateTableEntry(from, to, 0.0,
                new org.mpxj.Rate(120, org.mpxj.TimeUnit.HOURS)));
        resource.setCostRateTable(0, rates);
        var task = project.addTask();
        task.setName("Design");
        task.setStart(java.time.LocalDateTime.of(2026, 12, 7, 8, 0));
        task.setFinish(java.time.LocalDateTime.of(2026, 12, 8, 17, 0));
        var assignment = task.addResourceAssignment(resource);
        assignment.setStart(task.getStart());
        assignment.setFinish(task.getFinish());
        assignment.setWork(org.mpxj.Duration.getInstance(16, org.mpxj.TimeUnit.HOURS));
        assignment.setCost(1920.0);
        var withoutPeriods = (List<Map<String, Object>>) MppParser.projectJson(project).get("assignments");
        assertFalse(withoutPeriods.get(0).containsKey("periods"));
        var period = new org.mpxj.TimephasedWork();
        period.setStart(task.getStart());
        period.setFinish(task.getFinish());
        period.setAmountPerHour(org.mpxj.Duration.getInstance(1, org.mpxj.TimeUnit.HOURS));
        period.setTotalAmount(org.mpxj.Duration.getInstance(16, org.mpxj.TimeUnit.HOURS));
        assignment.set(org.mpxj.AssignmentField.RAW_TIMEPHASED_PLANNED_WORK, List.of(period));
        var json = MppParser.projectJson(project);
        var resources = (List<Map<String, Object>>) json.get("resources");
        assertEquals(50.0, resources.get(0).get("maxUnits"));
        assertEquals(120.0, resources.get(0).get("standardRate"));
        var assignments = (List<Map<String, Object>>) json.get("assignments");
        assertEquals(16.0, assignments.get(0).get("workHours"));
        assertEquals(1920.0, assignments.get(0).get("cost"));
        var periods = (List<Map<String, Object>>) assignments.get(0).get("periods");
        assertEquals(2, periods.size());
        assertEquals(8.0, periods.get(0).get("workHours"));
        assertEquals(8.0, periods.get(1).get("workHours"));
        // An explicit zero remains known zero rather than unavailable data.
        period.setAmountPerHour(org.mpxj.Duration.getInstance(0, org.mpxj.TimeUnit.HOURS));
        periods = (List<Map<String, Object>>) ((List<Map<String, Object>>) MppParser.projectJson(project).get("assignments")).get(0).get("periods");
        assertEquals(0.0, periods.get(0).get("workHours"));
    }

    @Test @SuppressWarnings("unchecked") void realResourcesIncludeAssignmentMetrics() throws Exception {
        var json = MppParser.parse(FIXTURES.resolve("resources.mpp"));
        var resources = (List<Map<String, Object>>) json.get("resources");
        var assignments = (List<Map<String, Object>>) json.get("assignments");
        assertFalse(resources.isEmpty());
        assertFalse(assignments.isEmpty());
        assertTrue(resources.stream().anyMatch(r -> r.containsKey("maxUnits")));
        assertTrue(assignments.stream().anyMatch(a -> a.containsKey("workHours")));
        for (var assignment : assignments) {
            assertTrue(resources.stream().anyMatch(r -> r.get("uid").equals(assignment.get("resourceUid"))));
        }
    }

    @Test void respectsPasswordProtection() {
        assertThrows(Exception.class, () -> tasks("password.mpp"));
    }
    @Test void rejectsNonMppContent() {
        assertThrows(Exception.class, () -> MppParser.parse(Path.of("../../assets/examples/sample-project.xml")));
    }

    @Test void workerParsesMultipleFilesAndHandlesErrors() throws Exception {
        Path tempDir = java.nio.file.Files.createTempDirectory("mpp-worker-test-");
        try {
            Path out1 = tempDir.resolve("out1.json");
            Path out2 = tempDir.resolve("out2.json");
            Path badOut = tempDir.resolve("bad.json");
            String javaBin = Path.of(System.getProperty("java.home"), "bin", "java").toString();
            Process process = new ProcessBuilder(
                    javaBin, "-Xmx256m", "-Djava.awt.headless=true",
                    "-cp", System.getProperty("java.class.path"),
                    MppParser.class.getName(), "--worker")
                    .start();
            try (var writer = new java.io.BufferedWriter(new java.io.OutputStreamWriter(
                    process.getOutputStream(), java.nio.charset.StandardCharsets.UTF_8));
                 var reader = new java.io.BufferedReader(new java.io.InputStreamReader(
                    process.getInputStream(), java.nio.charset.StandardCharsets.UTF_8))) {
                var mapper = new com.fasterxml.jackson.databind.ObjectMapper();
                assertTrue(mapper.readTree(reader.readLine()).path("ready").asBoolean());

                writer.write("{\"op\":\"ping\"}\n");
                writer.flush();
                assertTrue(mapper.readTree(reader.readLine()).path("ok").asBoolean());

                writer.write(mapper.writeValueAsString(Map.of(
                        "op", "parse",
                        "input", FIXTURES.resolve("baseline.mpp").toAbsolutePath().toString(),
                        "output", out1.toString())) + "\n");
                writer.flush();
                assertTrue(mapper.readTree(reader.readLine()).path("ok").asBoolean());
                assertEquals(14, mapper.readTree(out1.toFile()).path("tasks").size());

                writer.write(mapper.writeValueAsString(Map.of(
                        "op", "parse",
                        "input", FIXTURES.resolve("password.mpp").toAbsolutePath().toString(),
                        "output", badOut.toString())) + "\n");
                writer.flush();
                var err = mapper.readTree(reader.readLine());
                assertFalse(err.path("ok").asBoolean());
                assertEquals("MPP_PARSE_FAILED", err.path("code").asText());
                assertFalse(java.nio.file.Files.exists(badOut));

                writer.write(mapper.writeValueAsString(Map.of(
                        "op", "parse",
                        "input", FIXTURES.resolve("project2019.mpp").toAbsolutePath().toString(),
                        "output", out2.toString())) + "\n");
                writer.flush();
                assertTrue(mapper.readTree(reader.readLine()).path("ok").asBoolean());
                assertEquals(30, mapper.readTree(out2.toFile()).path("tasks").size());

                writer.write("{\"op\":\"quit\"}\n");
                writer.flush();
                assertTrue(mapper.readTree(reader.readLine()).path("ok").asBoolean());
                assertEquals(0, process.waitFor());
            } finally {
                process.destroyForcibly();
            }
        } finally {
            try (var walk = java.nio.file.Files.walk(tempDir)) {
                walk.sorted(java.util.Comparator.reverseOrder()).forEach(path -> {
                    try { java.nio.file.Files.deleteIfExists(path); } catch (Exception ignored) { }
                });
            }
        }
    }
}
