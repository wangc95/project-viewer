package com.projectviewer.parser;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.stream.Collectors;
import org.mpxj.Duration;
import org.mpxj.ProjectFile;
import org.mpxj.Relation;
import org.mpxj.ResourceAssignment;
import org.mpxj.Task;
import org.mpxj.TimeUnit;
import org.mpxj.mpp.MPPReader;

/** Isolated, read-only MPP reader. Does not use UniversalProjectReader or load subprojects. */
public final class MppParser {
    private static final long MAX_INPUT = 200L * 1024 * 1024;
    private static final int MAX_TASKS = 100_000;

    private MppParser() { }

    public static void main(String[] args) {
        if (args.length != 2) {
            System.err.println("USAGE: MppParser input.mpp output.json");
            System.exit(2);
        }
        Path output = Path.of(args[1]);
        try {
            new ObjectMapper().writeValue(output.toFile(), parse(Path.of(args[0])));
        } catch (Exception error) {
            try { Files.deleteIfExists(output); } catch (IOException ignored) { }
            // Do not print paths or file content, or bypass MPP password protection.
            System.err.println("MPP_PARSE_FAILED: 无法读取 MPP 文件；文件可能已损坏、受密码保护或格式不受支持。");
            System.exit(3);
        } catch (OutOfMemoryError error) {
            System.err.println("MPP_RESOURCE_LIMIT: 文件内容过大，超过本地解析内存限制。");
            System.exit(4);
        }
    }

    public static Map<String, Object> parse(Path input) throws Exception {
        return projectJson(readProject(input));
    }

    static ProjectFile readProject(Path input) throws Exception {
        long size = Files.size(input);
        if (size == 0 || size > MAX_INPUT) throw new IOException("Input size limit");
        byte[] magic = new byte[8];
        try (var stream = Files.newInputStream(input)) {
            if (stream.read(magic) != 8 || !java.util.Arrays.equals(magic,
                    new byte[]{(byte) 0xd0, (byte) 0xcf, 0x11, (byte) 0xe0, (byte) 0xa1, (byte) 0xb1, 0x1a, (byte) 0xe1})) {
                throw new IOException("Not an OLE MPP file");
            }
        }
        MPPReader reader = new MPPReader();
        reader.setReadPresentationData(false);
        reader.setRespectPasswordProtection(true);
        ProjectFile project = reader.read(input.toFile());
        if (project.getTasks().size() > MAX_TASKS) throw new IOException("Task limit");
        return project;
    }

    static Map<String, Object> projectJson(ProjectFile project) throws IOException {
        List<Map<String, Object>> tasks = new ArrayList<>();
        int skipped = 0;
        // Use tree order instead of raw file storage order, retaining outline hierarchy.
        for (Task task : project.getChildTasks()) {
            skipped += appendTask(task, project, tasks);
        }
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("schemaVersion", 1);
        result.put("format", "MPP");
        result.put("parser", "MPXJ 16.11.0");
        result.put("mppFileType", project.getProjectProperties().getMppFileType());
        var resources = new ArrayList<Map<String, Object>>();
        for (var resource : project.getResources()) {
            Integer uid = resource.getUniqueID();
            if (uid != null && uid > 0 && !resource.getNull()) {
                resources.add(Map.of("uid", uid, "id", resource.getID() == null ? uid : resource.getID(),
                        "name", Objects.toString(resource.getName(), "")));
            }
        }
        result.put("resources", resources);
        var references = new ArrayList<Map<String, Object>>();
        for (Task task : project.getTasks()) {
            Integer uid = task.getUniqueID();
            if (uid != null && uid > 0 && !task.getNull()) {
                references.add(Map.of("uid", uid, "id", task.getID() == null ? uid : task.getID(),
                        "name", Objects.toString(task.getName(), ""), "summary", task.getSummary() || task.hasChildTasks(),
                        "parentUid", parentUid(task)));
            }
        }
        result.put("taskReferences", references);
        result.put("tasks", tasks);
        result.put("skippedTasks", skipped);
        if (tasks.isEmpty()) result.put("noDisplayableTasks", true);
        return result;
    }

    private static int parentUid(Task task) {
        Integer parent = task.getParentTaskUniqueID();
        return parent == null ? 0 : parent;
    }

    private static int appendTask(Task task, ProjectFile project, List<Map<String, Object>> tasks) throws IOException {
        int skipped = 0;
        if (task.getOutlineLevel() != null && task.getOutlineLevel() > 128) throw new IOException("Outline depth limit");
        boolean projectSummary = Objects.equals(task.getUniqueID(), 0);
        if (!projectSummary && task.getName() != null && !task.getName().isBlank()) {
            LocalDateTime start = task.getStart();
            LocalDateTime finish = task.getFinish();
            if (start == null || finish == null || finish.isBefore(start)) {
                skipped++;
            } else {
                Map<String, Object> item = new LinkedHashMap<>();
                item.put("id", task.getID() == null ? task.getUniqueID() : task.getID());
                item.put("uid", task.getUniqueID());
                item.put("parentUid", parentUid(task));
                item.put("name", task.getName());
                item.put("start", start.toString());
                item.put("finish", finish.toString());
                item.put("level", task.getOutlineLevel() == null ? 1 : Math.max(1, task.getOutlineLevel()));
                item.put("summary", task.getSummary());
                item.put("milestone", task.getMilestone());
                item.put("critical", task.getCritical());
                item.put("progress", task.getPercentageComplete() == null ? 0 : task.getPercentageComplete().intValue());
                item.put("notes", task.getNotes() == null ? "" : task.getNotes());
                item.put("resourceUids", task.getResourceAssignments().stream()
                    .map(ResourceAssignment::getResourceUniqueID).filter(uid -> uid != null && uid > 0).distinct().toList());
                item.put("resource", task.getResourceAssignments().stream()
                    .map(ResourceAssignment::getResource).filter(Objects::nonNull)
                    .map(resource -> resource.getName()).filter(Objects::nonNull).distinct().collect(Collectors.joining("、")));
                Duration duration = task.getDuration();
                if (duration != null) {
                    double days = duration.convertUnits(TimeUnit.DAYS, project.getProjectProperties()).getDuration();
                    if (Double.isFinite(days)) item.put("durationDays", days);
                }
                List<Map<String, Object>> dependencies = new ArrayList<>();
                for (Relation relation : task.getPredecessors()) {
                    Task previous = relation.getPredecessorTask();
                    if (previous == null || previous.getUniqueID() == null) continue;
                    Map<String, Object> link = new LinkedHashMap<>();
                    link.put("id", previous.getID() == null ? previous.getUniqueID() : previous.getID());
                    if (previous.getUniqueID() > 0) link.put("uid", previous.getUniqueID());
                    link.put("type", relation.getType().name());
                    Duration lag = relation.getLag();
                    double days = lag == null ? 0 : lag.convertUnits(TimeUnit.DAYS, project.getProjectProperties()).getDuration();
                    if (Double.isFinite(days)) link.put("lagDays", days);
                    if (lag != null && Double.isFinite(lag.getDuration())) {
                        link.put("lagValue", lag.getDuration());
                        link.put("lagUnit", lag.getUnits().name());
                    }
                    dependencies.add(link);
                }
                item.put("dependencies", dependencies);
                if (task.getBaselineStart() != null && task.getBaselineFinish() != null) {
                    item.put("baselineStart", task.getBaselineStart().toString());
                    item.put("baselineFinish", task.getBaselineFinish().toString());
                }
                tasks.add(item);
            }
        }
        if (tasks.size() > MAX_TASKS) throw new IOException("Task limit");
        // MPXJ child tasks are only the tree embedded in this file; no subproject expansion.
        for (Task child : task.getChildTasks()) skipped += appendTask(child, project, tasks);
        return skipped;
    }
}
