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
    @Test void respectsPasswordProtection() {
        assertThrows(Exception.class, () -> tasks("password.mpp"));
    }
    @Test void rejectsNonMppContent() {
        assertThrows(Exception.class, () -> MppParser.parse(Path.of("../../assets/examples/sample-project.xml")));
    }
}
