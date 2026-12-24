package com.projectviewer.parser;

import com.fasterxml.jackson.core.JsonEncoding;
import com.fasterxml.jackson.core.JsonGenerator;
import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.awt.Color;
import java.io.BufferedOutputStream;
import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;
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
    private static final ObjectMapper JSON = new ObjectMapper();

    private MppParser() { }

    public static void main(String[] args) {
        if (args.length == 1 && "--worker".equals(args[0])) {
            runWorker();
            return;
        }
        if (args.length != 2) {
            System.err.println("USAGE: MppParser input.mpp output.json");
            System.exit(2);
        }
        Path output = Path.of(args[1]);
        try {
            parseToFile(Path.of(args[0]), output);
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

    private static void runWorker() {
        PrintStream protocolOut = new PrintStream(System.out, true, StandardCharsets.UTF_8);
        PrintStream quiet = new PrintStream(OutputStream.nullOutputStream());
        // Keep MPXJ/POI logs from corrupting the JSON-lines protocol or leaking data.
        System.setOut(quiet);
        System.setErr(quiet);
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8))) {
            protocolOut.println("{\"ready\":true}");
            String line;
            while ((line = reader.readLine()) != null) {
                if (line.isBlank()) continue;
                JsonNode request;
                try {
                    request = JSON.readTree(line);
                } catch (Exception error) {
                    protocolOut.println("{\"ok\":false,\"code\":\"MPP_PARSE_FAILED\"}");
                    continue;
                }
                String op = request.path("op").asText("");
                if ("quit".equals(op)) {
                    protocolOut.println("{\"ok\":true}");
                    return;
                }
                if ("ping".equals(op)) {
                    protocolOut.println("{\"ok\":true}");
                    continue;
                }
                if (!"parse".equals(op)) {
                    protocolOut.println("{\"ok\":false,\"code\":\"MPP_PARSE_FAILED\"}");
                    continue;
                }
                String inputPath = request.path("input").asText("");
                String outputPath = request.path("output").asText("");
                if (inputPath.isEmpty() || outputPath.isEmpty()) {
                    protocolOut.println("{\"ok\":false,\"code\":\"MPP_PARSE_FAILED\"}");
                    continue;
                }
                Path output = Path.of(outputPath);
                try {
                    parseToFile(Path.of(inputPath), output);
                    protocolOut.println("{\"ok\":true}");
                } catch (Exception error) {
                    try { Files.deleteIfExists(output); } catch (IOException ignored) { }
                    protocolOut.println("{\"ok\":false,\"code\":\"MPP_PARSE_FAILED\"}");
                } catch (OutOfMemoryError error) {
                    try { Files.deleteIfExists(output); } catch (IOException ignored) { }
                    protocolOut.println("{\"ok\":false,\"code\":\"MPP_RESOURCE_LIMIT\"}");
                    System.exit(4);
                }
            }
        } catch (IOException ignored) {
            // Stdin closed by parent process; exit cleanly.
        }
    }

    public static Map<String, Object> parse(Path input) throws Exception {
        return projectJson(readProject(input));
    }

    static void parseToFile(Path input, Path output) throws Exception {
        ProjectFile project = readProject(input);
        try (OutputStream out = new BufferedOutputStream(Files.newOutputStream(output), 64 * 1024)) {
            writeProjectJson(project, out);
        }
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
        ByteArrayOutputStream buffer = new ByteArrayOutputStream(16 * 1024);
        writeProjectJson(project, buffer);
        return JSON.readValue(buffer.toByteArray(), new TypeReference<>() { });
    }

    static void writeProjectJson(ProjectFile project, OutputStream output) throws IOException {
        Map<Integer, TaskStyle> styles = extractTaskStyles(project);
        var properties = project.getProjectProperties();
        try (JsonGenerator gen = JSON.createGenerator(output, JsonEncoding.UTF8)) {
            gen.writeStartObject();
            gen.writeNumberField("schemaVersion", 1);
            gen.writeStringField("format", "MPP");
            gen.writeStringField("parser", "MPXJ 16.11.0");
            Integer mppFileType = properties.getMppFileType();
            if (mppFileType != null) gen.writeNumberField("mppFileType", mppFileType);
            else gen.writeNullField("mppFileType");

            gen.writeArrayFieldStart("resources");
            for (Resource resource : project.getResources()) {
                Integer uid = resource.getUniqueID();
                if (uid != null && uid > 0 && !resource.getNull()) {
                    gen.writeStartObject();
                    gen.writeNumberField("uid", uid);
                    gen.writeNumberField("id", resource.getID() == null ? uid : resource.getID());
                    gen.writeStringField("name", Objects.toString(resource.getName(), ""));
                    if (resource.getType() != null) gen.writeStringField("type", resource.getType().name().toLowerCase(Locale.ROOT));
                    writeOptionalString(gen, "group", resource.getGroup());
                    writeOptionalString(gen, "materialLabel", resource.getMaterialLabel());
                    writeOptionalNumber(gen, "maxUnits", resource.getMaxUnits());
                    Rate rate = resource.getStandardRate();
                    if (rate != null && Double.isFinite(rate.getAmount())) {
                        gen.writeNumberField("standardRate", rate.getAmount());
                        gen.writeStringField("rateUnit", rate.getUnits().name());
                    }
                    writeOptionalDurationHours(gen, "workHours", resource.getWork(), properties);
                    writeOptionalNumber(gen, "cost", resource.getCost());
                    gen.writeEndObject();
                }
            }
            gen.writeEndArray();

            writeAssignmentsJson(gen, project);
            writeOptionalNumber(gen, "minutesPerDay", properties.getMinutesPerDay());
            writeOptionalNumber(gen, "minutesPerWeek", properties.getMinutesPerWeek());
            writeOptionalString(gen, "currencySymbol", properties.getCurrencySymbol());

            gen.writeArrayFieldStart("taskReferences");
            for (Task task : project.getTasks()) {
                Integer uid = task.getUniqueID();
                if (uid != null && uid > 0 && !task.getNull()) {
                    gen.writeStartObject();
                    gen.writeNumberField("uid", uid);
                    gen.writeNumberField("id", task.getID() == null ? uid : task.getID());
                    gen.writeStringField("name", Objects.toString(task.getName(), ""));
                    gen.writeBooleanField("summary", task.getSummary() || task.hasChildTasks());
                    gen.writeNumberField("parentUid", parentUid(task));
                    gen.writeEndObject();
                }
            }
            gen.writeEndArray();

            gen.writeArrayFieldStart("tasks");
            // counts[0] = written tasks, counts[1] = skipped tasks.
            int[] counts = new int[2];
            // Use tree order instead of raw file storage order, retaining outline hierarchy.
            for (Task task : project.getChildTasks()) {
                writeTask(gen, task, project, styles, counts);
            }
            gen.writeEndArray();

            gen.writeNumberField("skippedTasks", counts[1]);
            if (counts[0] == 0) gen.writeBooleanField("noDisplayableTasks", true);
            gen.writeEndObject();
        }
    }

    private static void writeOptionalString(JsonGenerator gen, String key, String value) throws IOException {
        if (value != null && !value.isBlank()) gen.writeStringField(key, value);
    }

    private static void writeOptionalNumber(JsonGenerator gen, String key, Number value) throws IOException {
        if (value != null && Double.isFinite(value.doubleValue())) gen.writeNumberField(key, value.doubleValue());
    }

    private static void writeOptionalDurationHours(JsonGenerator gen, String key, Duration value,
            org.mpxj.TimeUnitDefaultsContainer defaults) throws IOException {
        if (value == null) return;
        double hours = value.convertUnits(TimeUnit.HOURS, defaults).getDuration();
        if (Double.isFinite(hours)) gen.writeNumberField(key, hours);
    }

    private static void writeAssignmentsJson(JsonGenerator gen, ProjectFile project) throws IOException {
        gen.writeArrayFieldStart("assignments");
        Map<ProjectCalendar, Map<LocalDate, Double>> fullDayWorkCache = new IdentityHashMap<>();
        var properties = project.getProjectProperties();
        for (ResourceAssignment assignment : project.getResourceAssignments()) {
            Integer resourceUid = assignment.getResourceUniqueID();
            Integer taskUid = assignment.getTaskUniqueID();
            Resource resource = assignment.getResource();
            Task task = assignment.getTask();
            if (resourceUid == null || resourceUid <= 0 || taskUid == null || taskUid <= 0
                    || resource == null || resource.getNull() || task == null || task.getNull()) continue;
            gen.writeStartObject();
            gen.writeNumberField("resourceUid", resourceUid);
            gen.writeNumberField("taskUid", taskUid);
            if (task.getID() != null) gen.writeNumberField("taskId", task.getID());
            writeOptionalDurationHours(gen, "workHours", assignment.getWork(), properties);
            writeOptionalNumber(gen, "cost", assignment.getCost());
            writeOptionalNumber(gen, "units", assignment.getUnits());
            if (assignment.getStart() != null) gen.writeStringField("start", assignment.getStart().toString());
            if (assignment.getFinish() != null) gen.writeStringField("finish", assignment.getFinish().toString());
            Map<LocalDate, Double> periods = computeTimephasedDaily(assignment, fullDayWorkCache);
            if (!periods.isEmpty()) {
                gen.writeArrayFieldStart("periods");
                for (var entry : periods.entrySet()) {
                    if (!Double.isFinite(entry.getValue())) continue;
                    gen.writeStartObject();
                    gen.writeStringField("start", entry.getKey().atStartOfDay().toString());
                    gen.writeStringField("finish", entry.getKey().plusDays(1).atStartOfDay().toString());
                    gen.writeNumberField("workHours", entry.getValue());
                    gen.writeEndObject();
                }
                gen.writeEndArray();
            }
            gen.writeEndObject();
        }
        gen.writeEndArray();
    }

    @SuppressWarnings("unchecked")
    private static List<TimephasedWork> cachedWork(ResourceAssignment assignment, AssignmentField field) {
        Object value = assignment.getCachedValue(field);
        return value instanceof List<?> ? (List<TimephasedWork>) value : List.of();
    }

    private static Map<LocalDate, Double> computeTimephasedDaily(
            ResourceAssignment assignment,
            Map<ProjectCalendar, Map<LocalDate, Double>> fullDayWorkCache) {
        // Cached raw fields retain file data; getter fallbacks can synthesize a contour from total work.
        List<TimephasedWork> raw = new ArrayList<>(cachedWork(assignment, AssignmentField.RAW_TIMEPHASED_PLANNED_WORK));
        if (raw.isEmpty()) {
            raw.addAll(cachedWork(assignment, AssignmentField.RAW_TIMEPHASED_ACTUAL_REGULAR_WORK));
            raw.addAll(cachedWork(assignment, AssignmentField.RAW_TIMEPHASED_REMAINING_REGULAR_WORK));
            raw.addAll(cachedWork(assignment, AssignmentField.RAW_TIMEPHASED_ACTUAL_OVERTIME_WORK));
            raw.addAll(cachedWork(assignment, AssignmentField.RAW_TIMEPHASED_REMAINING_OVERTIME_WORK));
        }
        ProjectCalendar calendar = assignment.getEffectiveCalendar();
        if (raw.isEmpty() || calendar == null || raw.size() > 100_000) return Map.of();
        Map<LocalDate, Double> calendarDayCache = fullDayWorkCache.computeIfAbsent(calendar, ignored -> new HashMap<>());
        Map<LocalDate, Double> daily = new TreeMap<>();
        long visitedDays = 0;
        for (TimephasedWork value : raw) {
            LocalDateTime start = value.getStart(), finish = value.getFinish();
            if (start == null || finish == null || finish.isBefore(start)) continue;
            LocalDate startDate = start.toLocalDate();
            if (start.equals(finish)) {
                if (value.getTotalAmount() != null) {
                    double hours = value.getTotalAmount().convertUnits(TimeUnit.HOURS, calendar).getDuration();
                    if (Double.isFinite(hours) && hours >= 0) daily.merge(startDate, hours, Double::sum);
                }
                continue;
            }
            LocalDate finishDate = finish.toLocalDate();
            long days = ChronoUnit.DAYS.between(startDate, finishDate) + 1;
            visitedDays += days;
            if (visitedDays > 100_000) return Map.of();
            double calendarHours = calendar.getWork(start, finish, TimeUnit.HOURS).getDuration();
            boolean nonWorking = calendarHours == 0;
            double spanHours = nonWorking ? java.time.Duration.between(start, finish).toSeconds() / 3600.0 : calendarHours;
            Double rate = value.getAmountPerHour() == null ? null
                    : value.getAmountPerHour().convertUnits(TimeUnit.HOURS, calendar).getDuration();
            if (rate == null && value.getTotalAmount() != null && spanHours > 0) {
                rate = value.getTotalAmount().convertUnits(TimeUnit.HOURS, calendar).getDuration() / spanHours;
            }
            if (rate == null || !Double.isFinite(rate) || rate < 0) continue;
            if (days == 1) {
                if (spanHours > 0) daily.merge(startDate, rate * spanHours, Double::sum);
                continue;
            }
            for (LocalDate day = startDate; !day.isAfter(finishDate); day = day.plusDays(1)) {
                LocalDateTime dayStart = day.atStartOfDay();
                LocalDateTime nextDayStart = day.plusDays(1).atStartOfDay();
                LocalDateTime from = dayStart.isAfter(start) ? dayStart : start;
                LocalDateTime to = nextDayStart.isBefore(finish) ? nextDayStart : finish;
                if (!to.isAfter(from)) continue;
                double hours;
                if (nonWorking) {
                    hours = java.time.Duration.between(from, to).toSeconds() / 3600.0;
                } else if (from.equals(dayStart) && to.equals(nextDayStart)) {
                    hours = calendarDayCache.computeIfAbsent(day,
                            ignored -> calendar.getWork(dayStart, nextDayStart, TimeUnit.HOURS).getDuration());
                } else {
                    hours = calendar.getWork(from, to, TimeUnit.HOURS).getDuration();
                }
                if (hours > 0) daily.merge(day, rate * hours, Double::sum);
            }
        }
        return daily;
    }

    private static int parentUid(Task task) {
        Integer parent = task.getParentTaskUniqueID();
        return parent == null ? 0 : parent;
    }

    private static void writeTask(JsonGenerator gen, Task task, ProjectFile project,
                                  Map<Integer, TaskStyle> styles, int[] counts) throws IOException {
        if (task.getOutlineLevel() != null && task.getOutlineLevel() > 128) throw new IOException("Outline depth limit");
        boolean projectSummary = Objects.equals(task.getUniqueID(), 0);
        if (!projectSummary && task.getName() != null && !task.getName().isBlank()) {
            LocalDateTime start = task.getStart();
            LocalDateTime finish = task.getFinish();
            if (start == null || finish == null || finish.isBefore(start)) {
                counts[1]++;
            } else {
                counts[0]++;
                if (counts[0] > MAX_TASKS) throw new IOException("Task limit");
                var properties = project.getProjectProperties();
                gen.writeStartObject();
                Integer id = task.getID() == null ? task.getUniqueID() : task.getID();
                if (id != null) gen.writeNumberField("id", id);
                else gen.writeNullField("id");
                Integer uid = task.getUniqueID();
                if (uid != null) gen.writeNumberField("uid", uid);
                else gen.writeNullField("uid");
                gen.writeNumberField("parentUid", parentUid(task));
                gen.writeStringField("name", task.getName());
                gen.writeStringField("start", start.toString());
                gen.writeStringField("finish", finish.toString());
                gen.writeNumberField("level", task.getOutlineLevel() == null ? 1 : Math.max(1, task.getOutlineLevel()));
                gen.writeBooleanField("summary", task.getSummary());
                gen.writeBooleanField("milestone", task.getMilestone());
                gen.writeBooleanField("critical", task.getCritical());
                gen.writeNumberField("progress", task.getPercentageComplete() == null ? 0 : task.getPercentageComplete().intValue());
                gen.writeStringField("notes", task.getNotes() == null ? "" : task.getNotes());

                Set<Integer> resourceUids = new LinkedHashSet<>();
                Set<String> resourceNames = new LinkedHashSet<>();
                for (ResourceAssignment assignment : task.getResourceAssignments()) {
                    Integer rUid = assignment.getResourceUniqueID();
                    if (rUid != null && rUid > 0) resourceUids.add(rUid);
                    Resource resource = assignment.getResource();
                    if (resource != null && resource.getName() != null) resourceNames.add(resource.getName());
                }
                gen.writeArrayFieldStart("resourceUids");
                for (Integer rUid : resourceUids) gen.writeNumber(rUid);
                gen.writeEndArray();
                gen.writeStringField("resource", String.join("、", resourceNames));

                Duration duration = task.getDuration();
                if (duration != null) {
                    double days = duration.convertUnits(TimeUnit.DAYS, properties).getDuration();
                    if (Double.isFinite(days)) gen.writeNumberField("durationDays", days);
                }
                gen.writeArrayFieldStart("dependencies");
                for (Relation relation : task.getPredecessors()) {
                    Task previous = relation.getPredecessorTask();
                    if (previous == null || previous.getUniqueID() == null) continue;
                    gen.writeStartObject();
                    gen.writeNumberField("id", previous.getID() == null ? previous.getUniqueID() : previous.getID());
                    if (previous.getUniqueID() > 0) gen.writeNumberField("uid", previous.getUniqueID());
                    gen.writeStringField("type", relation.getType().name());
                    Duration lag = relation.getLag();
                    double days = lag == null ? 0 : lag.convertUnits(TimeUnit.DAYS, properties).getDuration();
                    if (Double.isFinite(days)) gen.writeNumberField("lagDays", days);
                    if (lag != null && Double.isFinite(lag.getDuration())) {
                        gen.writeNumberField("lagValue", lag.getDuration());
                        gen.writeStringField("lagUnit", lag.getUnits().name());
                    }
                    gen.writeEndObject();
                }
                gen.writeEndArray();
                if (task.getBaselineStart() != null && task.getBaselineFinish() != null) {
                    gen.writeStringField("baselineStart", task.getBaselineStart().toString());
                    gen.writeStringField("baselineFinish", task.getBaselineFinish().toString());
                }
                TaskStyle style = uid == null ? null : styles.get(uid);
                if (style != null) {
                    if (style.fontColor() != null) gen.writeStringField("fontColor", style.fontColor());
                    if (style.backgroundColor() != null) gen.writeStringField("backgroundColor", style.backgroundColor());
                }
                gen.writeEndObject();
            }
        }
        // MPXJ child tasks are only the tree embedded in this file; no subproject expansion.
        for (Task child : task.getChildTasks()) writeTask(gen, child, project, styles, counts);
    }
}
