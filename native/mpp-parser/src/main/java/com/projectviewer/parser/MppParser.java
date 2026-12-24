package com.projectviewer.parser;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.awt.Color;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Set;
import java.util.TreeMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.stream.Collectors;
import org.mpxj.Duration;
import org.mpxj.FieldType;
import org.mpxj.ProjectCalendar;
import org.mpxj.ProjectFile;
import org.mpxj.Rate;
import org.mpxj.Relation;
import org.mpxj.Resource;
import org.mpxj.ResourceAssignment;
import org.mpxj.Task;
import org.mpxj.TaskField;
import org.mpxj.TimeUnit;
import org.mpxj.View;
import org.mpxj.ViewState;
import org.mpxj.AssignmentField;
import org.mpxj.TimephasedWork;
import org.mpxj.mpp.BackgroundPattern;
import org.mpxj.mpp.GanttChartView;
import org.mpxj.mpp.MPPReader;
import org.mpxj.mpp.TableFontStyle;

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
        reader.setReadPresentationData(true);
        reader.setRespectPasswordProtection(true);
        ProjectFile project = reader.read(input.toFile());
        if (project.getTasks().size() > MAX_TASKS) throw new IOException("Task limit");
        return project;
    }

    record TaskStyle(String fontColor, String backgroundColor) { }

    static Map<Integer, TaskStyle> extractTaskStyles(ProjectFile project) {
        GanttChartView view = primaryGanttView(project);
        if (view == null) return Map.of();
        TableFontStyle[] styles = view.getTableFontStyles();
        if (styles == null || styles.length == 0) return Map.of();
        Map<Integer, String> rowFonts = new HashMap<>(), rowBgs = new HashMap<>();
        Map<Integer, String> nameFonts = new HashMap<>(), nameBgs = new HashMap<>();
        for (TableFontStyle style : styles) {
            if (style == null) continue;
            int rowUid = style.getRowUniqueID();
            if (rowUid <= 0) continue;
            FieldType field = style.getFieldType();
            boolean wholeRow = field == null;
            boolean nameCell = field == TaskField.NAME;
            if (!wholeRow && !nameCell) continue;
            Map<Integer, String> fonts = wholeRow ? rowFonts : nameFonts;
            Map<Integer, String> bgs = wholeRow ? rowBgs : nameBgs;
            if (style.getColorChanged()) {
                Color color = style.getColor();
                if (color != null) fonts.put(rowUid, hexColor(color));
                else fonts.remove(rowUid);
            }
            if (style.getBackgroundPatternChanged() && style.getBackgroundPattern() == BackgroundPattern.TRANSPARENT) {
                bgs.remove(rowUid);
            } else if (style.getBackgroundColorChanged()) {
                Color bg = style.getBackgroundColor();
                if (bg != null && style.getBackgroundPattern() != BackgroundPattern.TRANSPARENT) {
                    bgs.put(rowUid, hexColor(bg));
                } else {
                    bgs.remove(rowUid);
                }
            }
        }
        Set<Integer> uids = new HashSet<>();
        uids.addAll(rowFonts.keySet());
        uids.addAll(rowBgs.keySet());
        uids.addAll(nameFonts.keySet());
        uids.addAll(nameBgs.keySet());
        if (uids.isEmpty()) return Map.of();
        Map<Integer, TaskStyle> result = new HashMap<>();
        for (Integer uid : uids) {
            String font = rowFonts.containsKey(uid) ? rowFonts.get(uid) : nameFonts.get(uid);
            String bg = rowBgs.containsKey(uid) ? rowBgs.get(uid) : nameBgs.get(uid);
            if (font != null || bg != null) result.put(uid, new TaskStyle(font, bg));
        }
        return result;
    }

    private static GanttChartView primaryGanttView(ProjectFile project) {
        if (project.getViews() == null) return null;
        ViewState state = project.getViews().getViewState();
        String activeName = state == null ? null : state.getViewName();
        GanttChartView byDefault = null;
        GanttChartView first = null;
        for (View view : project.getViews()) {
            if (!(view instanceof GanttChartView gantt)) continue;
            if (first == null) first = gantt;
            if (activeName != null && activeName.equals(gantt.getName())) return gantt;
            if (byDefault == null && (Objects.equals(gantt.getID(), 1)
                    || "Gantt Chart".equalsIgnoreCase(gantt.getName())
                    || "甘特图".equals(gantt.getName()))) {
                byDefault = gantt;
            }
        }
        return byDefault != null ? byDefault : first;
    }

    static String hexColor(Color color) {
        return String.format(Locale.ROOT, "#%02X%02X%02X", color.getRed(), color.getGreen(), color.getBlue());
    }

    static Map<String, Object> projectJson(ProjectFile project) throws IOException {
        List<Map<String, Object>> tasks = new ArrayList<>();
        Map<Integer, TaskStyle> styles = extractTaskStyles(project);
        int skipped = 0;
        // Use tree order instead of raw file storage order, retaining outline hierarchy.
        for (Task task : project.getChildTasks()) {
            skipped += appendTask(task, project, styles, tasks);
        }
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("schemaVersion", 1);
        result.put("format", "MPP");
        result.put("parser", "MPXJ 16.11.0");
        result.put("mppFileType", project.getProjectProperties().getMppFileType());
        var resources = new ArrayList<Map<String, Object>>();
        for (Resource resource : project.getResources()) {
            Integer uid = resource.getUniqueID();
            if (uid != null && uid > 0 && !resource.getNull()) {
                Map<String, Object> item = new LinkedHashMap<>();
                item.put("uid", uid);
                item.put("id", resource.getID() == null ? uid : resource.getID());
                item.put("name", Objects.toString(resource.getName(), ""));
                if (resource.getType() != null) item.put("type", resource.getType().name().toLowerCase());
                putString(item, "group", resource.getGroup());
                putString(item, "materialLabel", resource.getMaterialLabel());
                putNumber(item, "maxUnits", resource.getMaxUnits());
                Rate rate = resource.getStandardRate();
                if (rate != null && Double.isFinite(rate.getAmount())) {
                    item.put("standardRate", rate.getAmount());
                    item.put("rateUnit", rate.getUnits().name());
                }
                putDurationHours(item, "workHours", resource.getWork(), project.getProjectProperties());
                putNumber(item, "cost", resource.getCost());
                resources.add(item);
            }
        }
        result.put("resources", resources);
        result.put("assignments", assignmentsJson(project));
        var properties = project.getProjectProperties();
        putNumber(result, "minutesPerDay", properties.getMinutesPerDay());
        putNumber(result, "minutesPerWeek", properties.getMinutesPerWeek());
        putString(result, "currencySymbol", properties.getCurrencySymbol());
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

    private static void putString(Map<String, Object> target, String key, String value) {
        if (value != null && !value.isBlank()) target.put(key, value);
    }

    private static void putNumber(Map<String, Object> target, String key, Number value) {
        if (value != null && Double.isFinite(value.doubleValue())) target.put(key, value.doubleValue());
    }

    private static void putDurationHours(Map<String, Object> target, String key, Duration value,
            org.mpxj.TimeUnitDefaultsContainer defaults) {
        if (value == null) return;
        double hours = value.convertUnits(TimeUnit.HOURS, defaults).getDuration();
        if (Double.isFinite(hours)) target.put(key, hours);
    }

    private static List<Map<String, Object>> assignmentsJson(ProjectFile project) {
        List<Map<String, Object>> result = new ArrayList<>();
        for (ResourceAssignment assignment : project.getResourceAssignments()) {
            Integer resourceUid = assignment.getResourceUniqueID();
            Integer taskUid = assignment.getTaskUniqueID();
            Resource resource = assignment.getResource();
            if (resourceUid == null || resourceUid <= 0 || taskUid == null || taskUid <= 0
                    || resource == null || resource.getNull() || assignment.getTask() == null || assignment.getTask().getNull()) continue;
            Map<String, Object> item = new LinkedHashMap<>();
            item.put("resourceUid", resourceUid);
            item.put("taskUid", taskUid);
            Task task = assignment.getTask();
            if (task != null && task.getID() != null) item.put("taskId", task.getID());
            putDurationHours(item, "workHours", assignment.getWork(), project.getProjectProperties());
            putNumber(item, "cost", assignment.getCost());
            putNumber(item, "units", assignment.getUnits());
            if (assignment.getStart() != null) item.put("start", assignment.getStart().toString());
            if (assignment.getFinish() != null) item.put("finish", assignment.getFinish().toString());
            List<Map<String, Object>> periods = timephasedPeriods(assignment, project);
            if (!periods.isEmpty()) item.put("periods", periods);
            result.add(item);
        }
        return result;
    }

    @SuppressWarnings("unchecked")
    private static List<TimephasedWork> cachedWork(ResourceAssignment assignment, AssignmentField field) {
        Object value = assignment.getCachedValue(field);
        return value instanceof List<?> ? (List<TimephasedWork>) value : List.of();
    }

    private static List<Map<String, Object>> timephasedPeriods(ResourceAssignment assignment, ProjectFile project) {
        // Cached raw fields retain file data; getter fallbacks can synthesize a contour from total work.
        List<TimephasedWork> raw = new ArrayList<>(cachedWork(assignment, AssignmentField.RAW_TIMEPHASED_PLANNED_WORK));
        if (raw.isEmpty()) {
            raw.addAll(cachedWork(assignment, AssignmentField.RAW_TIMEPHASED_ACTUAL_REGULAR_WORK));
            raw.addAll(cachedWork(assignment, AssignmentField.RAW_TIMEPHASED_REMAINING_REGULAR_WORK));
            raw.addAll(cachedWork(assignment, AssignmentField.RAW_TIMEPHASED_ACTUAL_OVERTIME_WORK));
            raw.addAll(cachedWork(assignment, AssignmentField.RAW_TIMEPHASED_REMAINING_OVERTIME_WORK));
        }
        ProjectCalendar calendar = assignment.getEffectiveCalendar();
        if (raw.isEmpty() || calendar == null || raw.size() > 100_000) return List.of();
        Map<LocalDate, Double> daily = new TreeMap<>();
        long visitedDays = 0;
        for (TimephasedWork value : raw) {
            LocalDateTime start = value.getStart(), finish = value.getFinish();
            if (start == null || finish == null || finish.isBefore(start)) continue;
            if (start.equals(finish)) {
                if (value.getTotalAmount() != null) {
                    double hours = value.getTotalAmount().convertUnits(TimeUnit.HOURS, calendar).getDuration();
                    if (Double.isFinite(hours) && hours >= 0) daily.merge(start.toLocalDate(), hours, Double::sum);
                }
                continue;
            }
            long days = ChronoUnit.DAYS.between(start.toLocalDate(), finish.toLocalDate()) + 1;
            visitedDays += days;
            if (visitedDays > 100_000) return List.of();
            double calendarHours = calendar.getWork(start, finish, TimeUnit.HOURS).getDuration();
            boolean nonWorking = calendarHours == 0;
            double spanHours = nonWorking ? java.time.Duration.between(start, finish).toSeconds() / 3600.0 : calendarHours;
            Double rate = value.getAmountPerHour() == null ? null
                    : value.getAmountPerHour().convertUnits(TimeUnit.HOURS, calendar).getDuration();
            if (rate == null && value.getTotalAmount() != null && spanHours > 0) {
                rate = value.getTotalAmount().convertUnits(TimeUnit.HOURS, calendar).getDuration() / spanHours;
            }
            if (rate == null || !Double.isFinite(rate) || rate < 0) continue;
            for (LocalDate day = start.toLocalDate(); !day.atStartOfDay().isAfter(finish); day = day.plusDays(1)) {
                LocalDateTime from = day.atStartOfDay().isAfter(start) ? day.atStartOfDay() : start;
                LocalDateTime to = day.plusDays(1).atStartOfDay().isBefore(finish) ? day.plusDays(1).atStartOfDay() : finish;
                if (!to.isAfter(from)) continue;
                double hours = nonWorking ? java.time.Duration.between(from, to).toSeconds() / 3600.0
                        : calendar.getWork(from, to, TimeUnit.HOURS).getDuration();
                if (hours > 0) daily.merge(day, rate * hours, Double::sum);
            }
        }
        List<Map<String, Object>> result = new ArrayList<>();
        for (var entry : daily.entrySet()) {
            if (!Double.isFinite(entry.getValue())) continue;
            result.add(Map.of("start", entry.getKey().atStartOfDay().toString(),
                    "finish", entry.getKey().plusDays(1).atStartOfDay().toString(), "workHours", entry.getValue()));
        }
        return result;
    }

    private static int parentUid(Task task) {
        Integer parent = task.getParentTaskUniqueID();
        return parent == null ? 0 : parent;
    }

    private static int appendTask(Task task, ProjectFile project, Map<Integer, TaskStyle> styles,
                                  List<Map<String, Object>> tasks) throws IOException {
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
                TaskStyle style = task.getUniqueID() == null ? null : styles.get(task.getUniqueID());
                if (style != null) {
                    if (style.fontColor() != null) item.put("fontColor", style.fontColor());
                    if (style.backgroundColor() != null) item.put("backgroundColor", style.backgroundColor());
                }
                tasks.add(item);
            }
        }
        if (tasks.size() > MAX_TASKS) throw new IOException("Task limit");
        // MPXJ child tasks are only the tree embedded in this file; no subproject expansion.
        for (Task child : task.getChildTasks()) skipped += appendTask(child, project, styles, tasks);
        return skipped;
    }
}
