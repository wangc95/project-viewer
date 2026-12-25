package com.projectviewer.parser;

import com.fasterxml.jackson.core.JsonParser;
import com.fasterxml.jackson.databind.DeserializationFeature;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.FilterOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PrintStream;
import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.UndeclaredThrowableException;
import java.math.BigDecimal;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.Files;
import java.nio.file.InvalidPathException;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.time.ZoneOffset;
import java.time.format.DateTimeParseException;
import java.util.Date;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.TimeZone;
import org.apache.poi.poifs.filesystem.POIFSFileSystem;
import org.mpxj.MPXJException;
import org.mpxj.ProjectCalendar;
import org.mpxj.ProjectFile;
import org.mpxj.Resource;
import org.mpxj.ResourceAssignment;
import org.mpxj.Task;
import org.mpxj.TaskMode;
import org.mpxj.TimeUnit;
import org.mpxj.mpp.MPPReader;

/** Private, opt-in MPP writer. The licensed SDK is provided on this process's classpath. */
public final class MppTaskWriter {
    private static final long MAX_MPP = 200L * 1024 * 1024;
    private static final int MAX_TASKS = 100_000;
    private static final int MAX_SMALL_FILE = 1024 * 1024;
    private static final int MPP_2010_FAMILY = 14;
    // The MPP14 property keys documented in the pinned MPXJ reader's PropsKey/MPP14Reader.
    private static final int PASSWORD_FLAG = 893386752;
    private static final int OPEN_PASSWORD_HASH = 893386756;
    private static final int WRITE_RESERVATION_HASH = 893386757;
    private static final ObjectMapper JSON = new ObjectMapper()
            .enable(JsonParser.Feature.STRICT_DUPLICATE_DETECTION)
            .enable(DeserializationFeature.FAIL_ON_TRAILING_TOKENS);
    private static final Set<String> FIELDS = Set.of(
            "operation", "uid", "name", "start", "finish", "progress", "notes", "fontColor", "backgroundColor");

    private MppTaskWriter() { }

    public static void main(String[] args) {
        PrintStream stdout = System.out;
        PrintStream stderr = System.err;
        // The parser and optional SDK must not leak project content, file paths, or license details.
        PrintStream quiet = new PrintStream(OutputStream.nullOutputStream());
        System.setOut(quiet);
        System.setErr(quiet);
        try {
            // MPP wall-clock times should not depend on the host's offset or daylight saving rules.
            TimeZone.setDefault(TimeZone.getTimeZone("UTC"));
            Integer uid = execute(args);
            if (uid != null) stdout.println("{\"uid\":" + uid + "}");
        } catch (VerificationFailure failure) {
            stderr.println(failure.code);
            System.exit(3);
        } catch (Failure failure) {
            stderr.println(failure.code);
            System.exit(2);
        } catch (InvalidPathException error) {
            stderr.println(Code.MPP_WRITE_INVALID);
            System.exit(2);
        } catch (OutOfMemoryError | StackOverflowError error) {
            stderr.println(Code.MPP_RESOURCE_LIMIT);
            System.exit(3);
        } catch (LinkageError error) {
            stderr.println(Code.MPP_WRITE_SDK);
            System.exit(2);
        } catch (Exception error) {
            stderr.println(Code.MPP_WRITE_FAILED);
            System.exit(2);
        }
    }

    private static Integer execute(String[] args) throws Exception {
        boolean probe = args.length == 3 && "probe".equals(args[0]);
        boolean prepare = args.length == 5 && "prepare".equals(args[0]);
        boolean prepareAndVerify = args.length == 6 && "prepare-verify".equals(args[0]);
        if (!probe && !prepare && !prepareAndVerify) throw fail(Code.MPP_WRITE_INVALID);
        Path input = Path.of(args[1]);
        Path requestPath = prepare || prepareAndVerify ? Path.of(args[2]) : null;
        Path license = Path.of(args[probe ? 2 : prepareAndVerify ? 4 : 4]);
        Path response = prepareAndVerify ? Path.of(args[5]) : null;
        JsonNode request = prepare || prepareAndVerify ? readJson(requestPath) : null;
        MppResourceChange resourceChange = prepare && isResourceChange(request)
                ? readResourceChange(request) : null;
        if (prepareAndVerify && isResourceChange(request)) resourceChange = readResourceChange(request);
        Change change = (prepare || prepareAndVerify) && resourceChange == null ? parseChange(request) : null;
        Path output = prepare || prepareAndVerify ? Path.of(args[3]) : null;
        if ((prepare || prepareAndVerify) && Files.exists(output, LinkOption.NOFOLLOW_LINKS)) {
            throw fail(Code.MPP_WRITE_INVALID);
        }

        // MPXJ reads the full embedded project without expanding links or going through the UI task list.
        ProjectFile source = readSource(input);
        Task sourceTask = (prepare || prepareAndVerify) && change != null ? validateTarget(source, change) : null;
        if ((prepare || prepareAndVerify) && resourceChange != null) validateResourceChange(source, resourceChange);
        checkNoExternalProjects(source, (prepare || prepareAndVerify) && change != null && change.op() == Operation.DELETE
                ? Code.MPP_WRITE_DELETE_BLOCKED : Code.MPP_WRITE_UNSUPPORTED);
        if ((prepare || prepareAndVerify) && change != null && change.options().hasChanges()) {
            if (change.child() != null && source.getTasks().size() >= MAX_TASKS - 1) throw fail(Code.MPP_RESOURCE_LIMIT);
            MppTaskOptions.validate(source, sourceTask, change.options(), change.child() == null ? null : change.child().options());
        }
        Schedule schedule = (prepare || prepareAndVerify) && change != null ? schedule(source, sourceTask, change) : null;
        DurationDelta duration = (prepare || prepareAndVerify) && change != null ? durationDelta(source, sourceTask, schedule) : null;
        Aspose sdk;
        try {
            sdk = new Aspose();
        } catch (ReflectiveOperationException | SecurityException error) {
            throw fail(Code.MPP_WRITE_SDK);
        }
        sdk.activate(license);
        FileInfo original = sdk.fileInfo(input, Code.MPP_WRITE_UNSUPPORTED);
        if (original.protectedFile()) throw fail(Code.MPP_WRITE_PROTECTED);
        if (!original.readable() || original.format() != sdk.mpp14) throw fail(Code.MPP_WRITE_UNSUPPORTED);
        Object project = sdk.open(input);
        sdk.checkNativeLinks(project, (prepare || prepareAndVerify) && change != null && change.op() == Operation.DELETE ? change.uid() : null);
        if (probe) return null;

        new MppNativeStyles().preserveExistingBackgroundPatterns(project, input);
        Integer styleViewUid = resourceChange == null ? MppViewStyleReader.primaryStyleViewId(input, source) : null;
        int uid = resourceChange != null
                ? sdk.applyResource(project, source, resourceChange)
                : sdk.apply(project, source, sourceTask, change, schedule, duration, styleViewUid);
        writeTemp(sdk, project, output, original);
        if (prepareAndVerify) {
            try {
                MppReadbackGuard.verifyPrepared(input, source, output, requestPath, uid, response);
            } catch (Exception error) {
                throw new VerificationFailure(MppReadbackGuard.diagnostic(error));
            }
        }
        return uid;
    }

    private static ProjectFile readSource(Path input) throws Failure {
        try {
            checkMppSize(input, Code.MPP_WRITE_UNSUPPORTED);
            ProjectFile project = MppParser.readProject(input);
            if (!"MPP".equals(project.getProjectProperties().getFileType())
                    || !Integer.valueOf(MPP_2010_FAMILY).equals(project.getProjectProperties().getMppFileType())) {
                throw fail(Code.MPP_WRITE_UNSUPPORTED);
            }
            checkUnprotectedMpp14(input, Code.MPP_WRITE_UNSUPPORTED, Code.MPP_WRITE_PROTECTED);
            return project;
        } catch (Failure failure) {
            throw failure;
        } catch (Exception error) {
            for (Throwable cause = error; cause != null; cause = cause.getCause()) {
                if (cause instanceof MPXJException && (MPXJException.PASSWORD_PROTECTED.equals(cause.getMessage())
                        || MPXJException.PASSWORD_PROTECTED_ENTER_PASSWORD.equals(cause.getMessage()))) {
                    throw fail(Code.MPP_WRITE_PROTECTED);
                }
                if (cause instanceof IOException && "Task limit".equals(cause.getMessage())) {
                    throw fail(Code.MPP_RESOURCE_LIMIT);
                }
            }
            throw fail(Code.MPP_WRITE_UNSUPPORTED);
        }
    }

    private static void checkUnprotectedMpp14(Path path, Code invalid, Code password) throws Failure, IOException {
        // Aspose documents isPasswordProtected(), but not whether it includes write-reservation passwords.
        // Read only the length/key table, never password values or any external paths.
        try (var file = new POIFSFileSystem(path.toFile(), true)) {
            if (!"MSProject.MPP14".equals(MPPReader.getFileFormat(file))) throw fail(invalid);
            try (var props = file.getRoot().createDocumentInputStream("Props14")) {
                if (props.available() < 16) throw fail(invalid);
                props.skipNBytes(12);
                int count = props.readUShort();
                props.skipNBytes(2);
                for (int i = 0; i < count; i++) {
                    if (props.available() < 12) throw fail(invalid);
                    int length = props.readInt();
                    int key = props.readInt();
                    props.skipNBytes(4);
                    int pad = length & 1;
                    if (length < 1 || length > props.available() - pad) throw fail(invalid);
                    if (key == OPEN_PASSWORD_HASH || key == WRITE_RESERVATION_HASH) throw fail(password);
                    if (key == PASSWORD_FLAG) {
                        if (props.read() != 0) throw fail(password);  // Includes write reservation (0x02).
                        length--;
                    }
                    props.skipNBytes((long) length + pad);
                }
            }
        }
    }

    private static void checkMppSize(Path file, Code invalid) throws Failure, IOException {
        if (!Files.isRegularFile(file)) throw fail(invalid);
        long size = Files.size(file);
        if (size == 0) throw fail(invalid);
        if (size > MAX_MPP) throw fail(Code.MPP_RESOURCE_LIMIT);
    }

    private static void writeTemp(Aspose sdk, Object project, Path output, FileInfo original) throws Exception {
        boolean created = false;
        boolean complete = false;
        try {
            // CREATE_NEW atomically rejects aliases to input and every other existing file, including symlinks.
            try (var stream = new LimitedOutput(Files.newOutputStream(output, StandardOpenOption.CREATE_NEW,
                    StandardOpenOption.WRITE))) {
                created = true;
                sdk.save(project, stream);
            }
            checkMppSize(output, Code.MPP_WRITE_FAILED);
            checkUnprotectedMpp14(output, Code.MPP_WRITE_FAILED, Code.MPP_WRITE_FAILED);
            FileInfo result = sdk.fileInfo(output, Code.MPP_WRITE_FAILED);
            if (!result.readable() || result.protectedFile() != original.protectedFile()
                    || result.format() != original.format() || result.application() != original.application()) {
                throw fail(Code.MPP_WRITE_FAILED);
            }
            complete = true;
        } catch (FileAlreadyExistsException error) {
            throw fail(Code.MPP_WRITE_INVALID);
        } catch (Exception error) {
            for (Throwable cause = error; cause != null; cause = cause.getCause()) {
                if (cause instanceof OutputLimit) throw fail(Code.MPP_RESOURCE_LIMIT);
            }
            throw error;
        } finally {
            if (created && !complete) {
                try { Files.deleteIfExists(output); } catch (IOException ignored) { }
            }
        }
    }

    static JsonNode readJson(Path file) throws Failure {
        try {
            if (!Files.isRegularFile(file)) throw fail(Code.MPP_WRITE_INVALID);
            try (InputStream stream = Files.newInputStream(file)) {
                byte[] bytes = stream.readNBytes(MAX_SMALL_FILE + 1);
                if (bytes.length > MAX_SMALL_FILE) throw fail(Code.MPP_RESOURCE_LIMIT);
                return JSON.readTree(bytes);
            }
        } catch (Failure failure) {
            throw failure;
        } catch (IOException error) {
            throw fail(Code.MPP_WRITE_INVALID);
        }
    }

    private static boolean isResourceChange(JsonNode data) {
        return data != null && data.isObject() && "resource".equals(data.path("scope").asText());
    }

    private static MppResourceChange readResourceChange(JsonNode data) throws Failure {
        try {
            return MppResourceChange.parse(data);
        } catch (IOException error) {
            throw fail(Code.MPP_WRITE_INVALID);
        }
    }

    static Change readChange(Path file) throws Failure {
        return parseChange(readJson(file));
    }

    private static Change parseChange(JsonNode data) throws Failure {
        if (data == null || !data.isObject()) throw fail(Code.MPP_WRITE_INVALID);
        for (var fields = data.fieldNames(); fields.hasNext();) {
            String field = fields.next();
            if (!FIELDS.contains(field) && !MppTaskOptions.FIELDS.contains(field)) throw fail(Code.MPP_WRITE_INVALID);
        }
        String operation = text(data, "operation");
        Operation op = switch (operation == null ? "" : operation) {
            case "add" -> Operation.ADD;
            case "edit" -> Operation.EDIT;
            case "delete" -> Operation.DELETE;
            default -> throw fail(Code.MPP_WRITE_INVALID);
        };
        Integer uid = integer(data, "uid");
        String name = text(data, "name");
        LocalDate start = day(data, "start");
        LocalDate finish = day(data, "finish");
        Integer progress = integer(data, "progress");
        String notes = text(data, "notes");
        String fontColor = color(data, "fontColor");
        String backgroundColor = color(data, "backgroundColor");
        if ((name != null && name.isBlank()) || (progress != null && (progress < 0 || progress > 100))
                || (start != null && finish != null && finish.isBefore(start))) throw fail(Code.MPP_WRITE_INVALID);
        MppTaskOptions options;
        try {
            options = MppTaskOptions.parse(data, op == Operation.ADD, op == Operation.EDIT);
        } catch (IOException error) {
            throw fail(Code.MPP_WRITE_INVALID);
        }
        boolean hasFields = name != null || start != null || finish != null || progress != null || notes != null
                || fontColor != null || backgroundColor != null || options.hasChanges();
        if (op == Operation.ADD) {
            if (uid != null || name == null || (options.isSummary()
                    ? start != null || finish != null || progress != null
                    : start == null || finish == null || progress == null)) throw fail(Code.MPP_WRITE_INVALID);
        } else if (uid == null || uid <= 0 || (op == Operation.DELETE ? hasFields : !hasFields)) {
            throw fail(Code.MPP_WRITE_INVALID);
        }
        Change child = options.child() == null ? null : parseChange(options.child());
        return new Change(op, uid, name, start, finish, progress, notes, fontColor, backgroundColor, options, child);
    }

    private static String color(JsonNode data, String field) throws Failure {
        String value = text(data, field);
        if (value == null) return null;
        if (!MppNativeStyles.isValidColorValue(value)) throw fail(Code.MPP_WRITE_INVALID);
        return MppNativeStyles.normalizeColor(value);
    }

    private static String text(JsonNode data, String field) throws Failure {
        JsonNode value = data.get(field);
        if (value == null) return null;
        if (!value.isTextual() || value.textValue().indexOf('\0') >= 0) throw fail(Code.MPP_WRITE_INVALID);
        return value.textValue();
    }

    private static Integer integer(JsonNode data, String field) throws Failure {
        JsonNode value = data.get(field);
        if (value == null) return null;
        if (!value.isIntegralNumber() || !value.canConvertToInt()) throw fail(Code.MPP_WRITE_INVALID);
        return value.intValue();
    }

    private static LocalDate day(JsonNode data, String field) throws Failure {
        String value = text(data, field);
        if (value == null) return null;
        try {
            if (value.matches("[0-9]{4}-[0-9]{2}-[0-9]{2}")) {
                LocalDate day = LocalDate.parse(value);
                if (day.getYear() > 0) return day;
            }
        } catch (DateTimeParseException ignored) { }
        throw fail(Code.MPP_WRITE_INVALID);
    }

    static void validateResourceChange(ProjectFile source, MppResourceChange change) throws Failure {
        var seen = new java.util.HashSet<Integer>();
        if (change.operation() == MppResourceChange.Operation.ADD) {
            String key = MppTaskOptions.nameKey(change.name());
            for (Resource resource : source.getResources()) {
                if (!resource.getNull() && key.equals(MppTaskOptions.nameKey(Objects.toString(resource.getName(), "")))) {
                    throw fail(Code.MPP_WRITE_RESOURCES);
                }
            }
            return;
        }
        for (int uid : change.uids()) {
            Resource resource = source.getResourceByUniqueID(uid);
            if (resource == null || resource.getNull() || uid <= 0 || !seen.add(uid)) {
                throw fail(Code.MPP_WRITE_RESOURCES);
            }
            if (change.operation() == MppResourceChange.Operation.EDIT && change.name() != null) {
                String key = MppTaskOptions.nameKey(change.name());
                for (Resource other : source.getResources()) {
                    if (other != resource && !other.getNull() && key.equals(MppTaskOptions.nameKey(Objects.toString(other.getName(), "")))) {
                        throw fail(Code.MPP_WRITE_RESOURCES);
                    }
                }
            }
            if (change.operation() == MppResourceChange.Operation.DELETE) {
                for (ResourceAssignment assignment : source.getResourceAssignments()) {
                    if (Objects.equals(assignment.getResourceUniqueID(), uid) && resourceAssignmentHistory(assignment)) {
                        throw fail(Code.MPP_WRITE_RESOURCE_HISTORY);
                    }
                }
            }
        }
    }

    static boolean resourceAssignmentHistory(ResourceAssignment assignment) {
        return MppTaskOptions.hasHistory(assignment)
                || nonzero(assignment.getWork()) || nonzero(assignment.getCost())
                || nonzero(assignment.getRemainingWork()) || nonzero(assignment.getRemainingCost())
                || !assignment.getRawTimephasedPlannedWork().isEmpty()
                || !assignment.getRawTimephasedActualRegularWork().isEmpty()
                || !assignment.getRawTimephasedActualOvertimeWork().isEmpty()
                || !assignment.getRawTimephasedActualCost().isEmpty()
                || !assignment.getRawTimephasedRemainingRegularWork().isEmpty()
                || !assignment.getRawTimephasedRemainingOvertimeWork().isEmpty()
                || !assignment.getRawTimephasedBudgetWork().isEmpty()
                || !assignment.getRawTimephasedBudgetCost().isEmpty();
    }

    private static boolean nonzero(org.mpxj.Duration value) { return value != null && value.getDuration() != 0; }
    private static boolean nonzero(Number value) { return value != null && value.doubleValue() != 0; }

    static Task validateTarget(ProjectFile source, Change change) throws Failure {
        if (change.op() == Operation.ADD) {
            if (source.getTasks().size() >= MAX_TASKS) throw fail(Code.MPP_RESOURCE_LIMIT);
            return null;
        }
        Task task = source.getTaskByUniqueID(change.uid());
        if (task == null) throw fail(Code.MPP_WRITE_TASK);
        Code blocked = change.op() == Operation.DELETE ? Code.MPP_WRITE_DELETE_BLOCKED : Code.MPP_WRITE_TASK;
        if (task.getNull() || isExternal(task)) throw fail(blocked);
        if (change.op() == Operation.DELETE) {
            if (task.getSummary() || task.hasChildTasks() || !task.getSuccessors().isEmpty()) throw fail(blocked);
        } else if ((task.getSummary() || task.hasChildTasks()) && change.hasScheduleOrProgress()) {
            throw fail(blocked);
        }
        return task;
    }

    static void checkNoExternalProjects(ProjectFile source, Code blocked) throws Failure {
        // An incomplete read cannot establish that the embedded project has no external references.
        String resourcePool = source.getProjectProperties().getResourcePoolFile();
        if (!source.getIgnoredErrors().isEmpty() || (resourcePool != null && !resourcePool.isBlank())) throw fail(blocked);
        for (Task task : source.getTasks()) {
            if (isExternal(task)) throw fail(blocked);
        }
    }

    private static boolean isExternal(Task task) {
        // Do not resolve/expand subprojects. Use only metadata embedded in this MPP.
        String subproject = task.getSubprojectFile();
        return task.getExternalTask() || task.getExternalProject() || (subproject != null && !subproject.isBlank())
                || task.getSubprojectGUID() != null || task.getSubprojectReadOnly()
                || nonzero(task.getSubprojectTasksUniqueIDOffset()) || nonzero(task.getSubprojectTaskUniqueID())
                || nonzero(task.getSubprojectTaskID());
    }

    private static boolean nonzero(Integer value) {
        return value != null && value != 0;
    }

    static Schedule schedule(ProjectFile source, Task task, Change change) throws Failure {
        LocalDate startDay = change.start();
        LocalDate finishDay = change.finish();
        if (startDay == null && finishDay == null) return new Schedule(null, null);
        LocalDateTime oldStart = task == null ? null : task.getStart();
        LocalDateTime oldFinish = task == null ? null : task.getFinish();
        LocalTime startClock = oldStart == null ? source.getProjectProperties().getDefaultStartTime() : oldStart.toLocalTime();
        LocalTime finishClock = oldFinish == null ? source.getProjectProperties().getDefaultEndTime() : oldFinish.toLocalTime();
        boolean milestone = task != null && task.getMilestone();
        if (milestone) {
            // If one stored endpoint lacks a clock time, the other milestone endpoint supplies it.
            if (oldStart == null && oldFinish != null) startClock = finishClock;
            if (oldFinish == null) finishClock = startClock;
        }
        startClock = startClock == null ? LocalTime.of(8, 0) : startClock;
        finishClock = finishClock == null ? (milestone ? startClock : LocalTime.of(17, 0)) : finishClock;
        LocalDateTime start = startDay == null ? null : startDay.atTime(startClock);
        LocalDateTime finish = finishDay == null ? null : finishDay.atTime(finishClock);
        LocalDateTime effectiveStart = start == null ? oldStart : start;
        LocalDateTime effectiveFinish = finish == null ? oldFinish : finish;
        if (milestone && (effectiveStart == null || effectiveFinish == null
                || !effectiveStart.toLocalDate().equals(effectiveFinish.toLocalDate()))) throw fail(Code.MPP_WRITE_INVALID);
        if (effectiveStart != null && effectiveFinish != null && effectiveFinish.isBefore(effectiveStart)) {
            throw fail(Code.MPP_WRITE_INVALID);
        }
        return new Schedule(start, finish);
    }

    static DurationDelta durationDelta(ProjectFile source, Task task, Schedule days) throws Failure {
        if ((days.start() == null && days.finish() == null) || (task != null && task.getMilestone())) return null;
        LocalDateTime start = days.start() == null ? task.getStart() : days.start();
        LocalDateTime finish = days.finish() == null ? task.getFinish() : days.finish();
        if (start == null || finish == null) throw fail(Code.MPP_WRITE_INVALID);
        var old = task == null ? null : task.getDuration();
        boolean elapsed = old != null && old.getUnits().isElapsed();
        boolean keepUnits = old != null;
        ProjectCalendar calendar = task == null ? source.getDefaultCalendar() : task.getEffectiveCalendar();
        double minutes = elapsed || calendar == null ? 0 : calendar.getWork(start, finish, TimeUnit.MINUTES).getDuration();
        if (elapsed || calendar == null || (task == null && minutes == 0)) {
            // A new regular task on a nonworking day still has a nonzero span.
            minutes = java.time.Duration.between(start, finish).toMillis() / 60_000.0;
            keepUnits = keepUnits && elapsed;
            elapsed = true;
        }
        TimeUnit unit = elapsed ? TimeUnit.ELAPSED_MINUTES : TimeUnit.MINUTES;
        if (keepUnits) {
            double previous = old.convertUnits(unit, source.getProjectProperties()).getDuration();
            if (Math.abs(previous - minutes) < 0.05) return null; // MPP stores duration in tenths of a minute.
        }
        if (!Double.isFinite(minutes) || minutes <= 0 || minutes > Integer.MAX_VALUE / 10.0) {
            throw fail(Code.MPP_WRITE_INVALID);
        }
        return new DurationDelta(minutes, elapsed, keepUnits);
    }

    private record FileInfo(int format, int application, boolean readable, boolean protectedFile) { }
    record Schedule(LocalDateTime start, LocalDateTime finish) { }
    record DurationDelta(double minutes, boolean elapsed, boolean keepUnits) { }
    enum Operation { ADD, EDIT, DELETE }
    record Change(Operation op, Integer uid, String name, LocalDate start, LocalDate finish, Integer progress, String notes,
                  String fontColor, String backgroundColor, MppTaskOptions options, Change child) {
        boolean hasScheduleOrProgress() { return start != null || finish != null || progress != null; }
        boolean hasColors() { return fontColor != null || backgroundColor != null; }
    }

    enum Code {
        MPP_WRITE_SDK, MPP_WRITE_LICENSE, MPP_WRITE_UNSUPPORTED, MPP_WRITE_PROTECTED, MPP_WRITE_DELETE_BLOCKED,
        MPP_WRITE_TASK, MPP_WRITE_INVALID, MPP_WRITE_FAILED, MPP_WRITE_PARENT, MPP_WRITE_RESOURCES,
        MPP_WRITE_RESOURCE_HISTORY, MPP_WRITE_PREDECESSORS, MPP_WRITE_CYCLE, MPP_RESOURCE_LIMIT
    }

    static final class Failure extends Exception {
        final Code code;
        private Failure(Code code) { this.code = code; }
    }

    private static final class VerificationFailure extends Exception {
        final String code;

        private VerificationFailure(String code) { this.code = code; }
    }

    static Failure fail(Code code) { return new Failure(code); }

    private static final class OutputLimit extends IOException { }

    private static final class LimitedOutput extends FilterOutputStream {
        private long remaining = MAX_MPP;

        LimitedOutput(OutputStream out) { super(out); }

        @Override public void write(int b) throws IOException {
            if (remaining == 0) throw new OutputLimit();
            out.write(b);
            remaining--;
        }

        @Override public void write(byte[] bytes, int offset, int length) throws IOException {
            if (length > remaining) throw new OutputLimit();
            out.write(bytes, offset, length);
            remaining -= length;
        }
    }

    /** Bind documented Java signatures up front so an incompatible local SDK also fails probe. */
    private static final class Aspose {
        // The SDK exposes its unset dates as DateTime.MinValue (year 1).
        private static final long FIRST_REAL_DATE = LocalDate.of(2, 1, 1).atStartOfDay().toInstant(ZoneOffset.UTC).toEpochMilli();

        private final int mpp14, none, manual, defaultBaseline;
        private final byte minute, elapsedMinute;
        private final Constructor<?> license, project, options, assignmentBaseline;
        private final Method getAssignmentBaselines, getBaselineByType, addAssignmentBaseline, setBaselineNumber;
        private final Method baselineStart, baselineFinish, setBaselineStart, setBaselineFinish, setBaselineWork, setBaselineCost;
        private final Method setLicense, getInfo, format, application, readable, protectedFile;
        private final Method getRoot, getLinks, getMode, setMode, save, getDuration, allTasks;
        private final Method getAssignments, assignmentUid, assignmentTask, assignmentResource, resourceUid;
        private final Method assignmentStart, assignmentFinish, assignmentResume, setAssignmentResume, assignmentStop, setAssignmentStop;
        private final Method getResources, resourceAdd, resourceByUid, resourceDelete, resourceName, setResourceName;
        private final Method resourceType, setResourceType, resourceGroup, setResourceGroup, resourceMaxUnits, setResourceMaxUnits;
        private final Method resourceStandardRate, setResourceStandardRate, resourceStandardRateFormat, setResourceStandardRateFormat;
        private final Method assignmentDelete;
        private final Method setClearVba, setWriteVba, setRemoveInvalidAssignments, setWriteViews, setWriteFilters, setWriteGroups;
        private final Method children, add, byUid, uid, id, parent, outlineLevel;
        private final Method isSummary, isSubproject, isExternal, externalProject, subprojectName;
        private final Method successors, predecessor, successor, crossProjectLink, delete;
        private final Method getTaskStart, getTaskFinish;
        private final Method setName, setStart, setFinish, setManualStart, setManualFinish, setDuration, setManualDuration;
        private final Method setStartText, setFinishText;
        private final Method durationFormat, convertDuration, setProgress, setNotes, setNotesRtf, isManual, nullableToBoolean;

        Aspose() throws ReflectiveOperationException {
            Class<?> licenseClass = type("License"), projectClass = type("Project"), infoClass = type("ProjectFileInfo");
            Class<?> optionsClass = type("MPPSaveOptions"), task = type("Task"), collection = type("TaskCollection");
            Class<?> link = type("TaskLink"), duration = type("Duration"), nullable = type("NullableBool");
            license = licenseClass.getConstructor();
            project = projectClass.getConstructor(InputStream.class);
            options = optionsClass.getConstructor();
            mpp14 = type("FileFormat").getField("MPP14").getInt(null);
            none = type("CalculationMode").getField("None").getInt(null);
            manual = type("CalculationMode").getField("Manual").getInt(null);
            minute = type("TimeUnitType").getField("Minute").getByte(null);
            elapsedMinute = type("TimeUnitType").getField("ElapsedMinute").getByte(null);
            setLicense = licenseClass.getMethod("setLicense", InputStream.class);
            getInfo = projectClass.getMethod("getProjectFileInfo", InputStream.class);
            format = infoClass.getMethod("getProjectFileFormat");
            application = infoClass.getMethod("getProjectApplicationInfo");
            readable = infoClass.getMethod("canRead");
            protectedFile = infoClass.getMethod("isPasswordProtected");
            getRoot = projectClass.getMethod("getRootTask");
            getLinks = projectClass.getMethod("getTaskLinks");
            allTasks = projectClass.getMethod("enumerateAllChildTasks");
            getMode = projectClass.getMethod("getCalculationMode");
            Class<?> assignment = type("ResourceAssignment"), resource = type("Resource");
            Class<?> baseline = type("AssignmentBaseline"), baselines = type("AssignmentBaselineCollection");
            defaultBaseline = type("BaselineType").getField("Baseline").getInt(null);
            assignmentBaseline = baseline.getConstructor();
            getAssignmentBaselines = assignment.getMethod("getBaselines");
            getBaselineByType = baselines.getMethod("getByType", int.class);
            addAssignmentBaseline = baselines.getMethod("add", baseline);
            setBaselineNumber = baseline.getMethod("setBaselineNumber", int.class);
            baselineStart = baseline.getMethod("getStart");
            baselineFinish = baseline.getMethod("getFinish");
            setBaselineStart = baseline.getMethod("setStart", Date.class);
            setBaselineFinish = baseline.getMethod("setFinish", Date.class);
            setBaselineWork = baseline.getMethod("setWork", duration);
            setBaselineCost = baseline.getMethod("setCost", BigDecimal.class);
            getAssignments = projectClass.getMethod("getResourceAssignments");
            getResources = projectClass.getMethod("getResources");
            Class<?> resourceCollection = type("ResourceCollection");
            resourceAdd = resourceCollection.getMethod("add");
            resourceByUid = resourceCollection.getMethod("getByUid", int.class);
            assignmentUid = assignment.getMethod("getUid");
            assignmentTask = assignment.getMethod("getTask");
            assignmentResource = assignment.getMethod("getResource");
            resourceUid = resource.getMethod("getUid");
            resourceDelete = resource.getMethod("delete");
            resourceName = resource.getMethod("getName");
            setResourceName = resource.getMethod("setName", String.class);
            resourceType = resource.getMethod("getType");
            setResourceType = resource.getMethod("setType", int.class);
            resourceGroup = resource.getMethod("getGroup");
            setResourceGroup = resource.getMethod("setGroup", String.class);
            resourceMaxUnits = resource.getMethod("getMaxUnits");
            setResourceMaxUnits = resource.getMethod("setMaxUnits", double.class);
            resourceStandardRate = resource.getMethod("getStandardRate");
            setResourceStandardRate = resource.getMethod("setStandardRate", BigDecimal.class);
            resourceStandardRateFormat = resource.getMethod("getStandardRateFormat");
            setResourceStandardRateFormat = resource.getMethod("setStandardRateFormat", int.class);
            assignmentDelete = assignment.getMethod("delete");
            assignmentStart = assignment.getMethod("getStart");
            assignmentFinish = assignment.getMethod("getFinish");
            assignmentResume = assignment.getMethod("getResume");
            setAssignmentResume = assignment.getMethod("setResume", Date.class);
            assignmentStop = assignment.getMethod("getStop");
            setAssignmentStop = assignment.getMethod("setStop", Date.class);
            setMode = projectClass.getMethod("setCalculationMode", int.class);
            getDuration = projectClass.getMethod("getDuration", double.class, byte.class);
            save = projectClass.getMethod("save", OutputStream.class, type("SimpleSaveOptions"));
            setClearVba = optionsClass.getMethod("setClearVba", boolean.class);
            setWriteVba = optionsClass.getMethod("setWriteVba", boolean.class);
            setRemoveInvalidAssignments = optionsClass.getMethod("setRemoveInvalidAssignments", boolean.class);
            setWriteViews = optionsClass.getMethod("setWriteViewData", boolean.class);
            setWriteFilters = optionsClass.getMethod("setWriteFilters", boolean.class);
            setWriteGroups = optionsClass.getMethod("setWriteGroups", boolean.class);
            children = task.getMethod("getChildren");
            add = collection.getMethod("add", String.class);
            byUid = collection.getMethod("getByUid", int.class);
            uid = task.getMethod("getUid");
            id = task.getMethod("getId");
            parent = task.getMethod("getParentTask");
            outlineLevel = task.getMethod("getOutlineLevel");
            isSummary = task.getMethod("isSummary");
            isSubproject = task.getMethod("isSubproject");
            isExternal = task.getMethod("isExternalTask");
            externalProject = task.getMethod("getExternalTaskProject");
            subprojectName = task.getMethod("getSubprojectName");
            successors = task.getMethod("getSuccessors");
            predecessor = link.getMethod("getPredTask");
            successor = link.getMethod("getSuccTask");
            crossProjectLink = link.getMethod("isCrossProject");
            delete = task.getMethod("delete");
            getTaskStart = task.getMethod("getStart");
            getTaskFinish = task.getMethod("getFinish");
            setName = task.getMethod("setName", String.class);
            setStart = task.getMethod("setStart", Date.class);
            setFinish = task.getMethod("setFinish", Date.class);
            setManualStart = task.getMethod("setManualStart", Date.class);
            setManualFinish = task.getMethod("setManualFinish", Date.class);
            setStartText = task.getMethod("setStartText", String.class);
            setFinishText = task.getMethod("setFinishText", String.class);
            setManualDuration = task.getMethod("setManualDuration", duration);
            setDuration = task.getMethod("setDuration", duration);
            durationFormat = task.getMethod("getDurationFormat");
            convertDuration = duration.getMethod("convert", byte.class);
            setProgress = task.getMethod("setPercentComplete", int.class);
            setNotes = task.getMethod("setNotesText", String.class);
            setNotesRtf = task.getMethod("setNotesRTF", String.class);
            isManual = task.getMethod("isManual");
            nullableToBoolean = nullable.getMethod("to_Boolean", nullable);
        }

        void activate(Path path) throws Failure {
            try {
                if (!Files.isRegularFile(path) || Files.size(path) == 0 || Files.size(path) > MAX_SMALL_FILE) {
                    throw fail(Code.MPP_WRITE_LICENSE);
                }
                // The signed license stream is verified by the SDK; there is no documented isLicensed API.
                try (InputStream stream = Files.newInputStream(path)) {
                    invoke(setLicense, construct(license), stream);
                }
            } catch (Exception error) {
                throw fail(Code.MPP_WRITE_LICENSE);
            }
        }

        FileInfo fileInfo(Path file, Code errorCode) throws Failure {
            try (InputStream stream = Files.newInputStream(file)) {
                Object info = invoke(getInfo, null, stream);
                return new FileInfo((int) invoke(format, info), (int) invoke(application, info),
                        (boolean) invoke(readable, info), (boolean) invoke(protectedFile, info));
            } catch (Exception error) {
                throw fail(errorCode);
            }
        }

        Object open(Path file) throws Failure {
            // Do not give the SDK a writable path, or supply a project password/subproject resolver.
            try (InputStream stream = Files.newInputStream(file)) {
                return construct(project, stream);
            } catch (Exception error) {
                throw fail(Code.MPP_WRITE_UNSUPPORTED);
            }
        }

        int applyResource(Object project, ProjectFile source, MppResourceChange change) throws Exception {
            validateResourceChange(source, change);
            Object resources = invoke(getResources, project);
            if (change.operation() == MppResourceChange.Operation.ADD) {
                Object resource = invoke(resourceAdd, resources);
                applyResourceFields(resource, change);
                int addedUid = (int) invoke(resourceUid, resource);
                if (addedUid <= 0) throw fail(Code.MPP_WRITE_RESOURCES);
                return addedUid;
            }
            Object first = null;
            for (int uid : change.uids()) {
                Object resource = invoke(resourceByUid, resources, uid);
                if (resource == null) throw fail(Code.MPP_WRITE_RESOURCES);
                if (first == null) first = resource;
                if (change.operation() == MppResourceChange.Operation.DELETE) {
                    // Delete only safe, empty assignment rows. Validation above is performed for the whole batch first.
                    var assignments = new java.util.ArrayList<Object>();
                    for (Object assignment : (Iterable<?>) invoke(getAssignments, project)) assignments.add(assignment);
                    for (Object assignment : assignments) {
                        Object assigned = invoke(assignmentResource, assignment);
                        if (assigned != null && (int) invoke(resourceUid, assigned) == uid) invoke(assignmentDelete, assignment);
                    }
                    invoke(resourceDelete, resource);
                } else {
                    applyResourceFields(resource, change);
                }
            }
            return (int) invoke(resourceUid, first);
        }

        private void applyResourceFields(Object resource, MppResourceChange change) throws Exception {
            if (change.name() != null) invoke(setResourceName, resource, change.name());
            if (change.type() != null) invoke(setResourceType, resource, MppResourceChange.resourceType(change.type()));
            if (change.group() != null) invoke(setResourceGroup, resource, change.group());
            if (change.maxUnits() != null) invoke(setResourceMaxUnits, resource, change.maxUnits());
            if (change.standardRate() != null) invoke(setResourceStandardRate, resource, BigDecimal.valueOf(change.standardRate()));
            if (change.rateUnit() != null) invoke(setResourceStandardRateFormat, resource,
                    MppResourceChange.rateFormat(change.rateUnit()));
        }

        int apply(Object project, ProjectFile source, Task sourceTask, Change change, Schedule days, DurationDelta duration,
                  Integer styleViewUid)
                throws Exception {
            int originalMode = (int) invoke(getMode, project);
            int result;
            if (change.options().hasChanges() && change.op() != Operation.DELETE) {
                result = mutateWithOptions(project, source, sourceTask, change, days, duration, styleViewUid);
            } else {
                result = mutate(project, source, sourceTask, change, days, duration, styleViewUid);
                restoreManualSchedule(project, source);
                restoreAssignmentFields(project, source);
            }
            // Keep the source preference if this SDK persists the mode; do not call Recalculate.
            if ((int) invoke(getMode, project) != originalMode) invoke(setMode, project, originalMode);
            return result;
        }

        private int mutateWithOptions(Object project, ProjectFile source, Task sourceTask, Change change,
                                      Schedule days, DurationDelta duration, Integer styleViewUid) throws Exception {
            MppTaskOptions options = change.options();
            int oldParent = sourceTask == null ? 0 : MppTaskOptions.parentUid(sourceTask);
            int newParent = options.parentUid() == null ? oldParent : options.parentUid();
            boolean add = change.op() == Operation.ADD;
            boolean move = !add && newParent != oldParent;
            var parents = new java.util.LinkedHashSet<Integer>();
            invoke(setMode, project, none);
            MppNativeOutline outline = add || move ? new MppNativeOutline() : null;
            Object task;
            if (add) {
                task = outline.addTask(project, newParent, change.name());
                if (newParent > 0) parents.add(newParent);
            } else if (move) {
                task = outline.moveTask(project, change.uid(), newParent);
                parents.add(oldParent);
                parents.add(newParent);
            } else {
                task = invoke(byUid, invoke(children, invoke(getRoot, project)), change.uid());
            }
            if (task == null) throw fail(Code.MPP_WRITE_TASK);
            int result = (int) invoke(uid, task);
            if (result <= 0 || (add ? source.getTaskByUniqueID(result) != null : result != change.uid())) {
                throw fail(Code.MPP_WRITE_TASK);
            }
            applyScalars(project, source, sourceTask, task, change, days, duration, styleViewUid);
            Object childTask = null;
            if (options.isSummary()) {
                if (change.child() != null) {
                    Change child = change.child();
                    childTask = outline.addTask(project, result, child.name());
                    int childUid = (int) invoke(uid, childTask);
                    if (childUid <= 0 || childUid == result || source.getTaskByUniqueID(childUid) != null) throw fail(Code.MPP_WRITE_TASK);
                    Schedule childDays = schedule(source, null, child);
                    applyScalars(project, source, null, childTask, child, childDays, durationDelta(source, null, childDays), styleViewUid);
                } else {
                    Task previous = source.getTaskByUniqueID(options.childUid());
                    parents.add(MppTaskOptions.parentUid(previous));
                    outline.moveTask(project, options.childUid(), result);
                }
                parents.add(result);
            }
            restoreManualSchedule(project, source);
            if (!parents.isEmpty()) outline.updateSummaries(project, source, parents.stream().mapToInt(Integer::intValue).toArray());
            if (options.hasRelationships() || (childTask != null && change.child().options().hasRelationships())) {
                var relationships = new MppNativeRelationships();
                relationships.apply(project, task, source, options);
                if (childTask != null) relationships.apply(project, childTask, source, change.child().options());
            }
            restoreAssignmentFields(project, source);
            return result;
        }

        private void restoreManualSchedule(Object project, ProjectFile source) throws Exception {
            // For manual tasks these setters write the independent scheduled fields.
            // The SDK can load those fields as unset or return the displayed schedule instead.
            for (Object task : (Iterable<?>) invoke(allTasks, project)) {
                Task original = source.getTaskByUniqueID((int) invoke(uid, task));
                if (original == null || original.getTaskMode() != TaskMode.MANUALLY_SCHEDULED
                        || !(boolean) invoke(nullableToBoolean, null, invoke(isManual, task))) continue;
                preserveScheduledDate(task, original.getScheduledStart(), getTaskStart, setStart);
                preserveScheduledDate(task, original.getScheduledFinish(), getTaskFinish, setFinish);
                Object value = timeDuration(project, source, original.getScheduledDuration());
                if (value != null) invoke(setDuration, task, value);
            }
        }

        private void preserveScheduledDate(Object task, LocalDateTime original, Method getter, Method setter) throws Exception {
            if (original == null) return;
            Date date = asDate(original);
            if (!date.equals(invoke(getter, task))) invoke(setter, task, date);
        }

        private Object timeDuration(Object project, ProjectFile source, org.mpxj.Duration value) throws Exception {
            if (value == null || value.getUnits() == TimeUnit.PERCENT || value.getUnits() == TimeUnit.ELAPSED_PERCENT) return null;
            boolean elapsed = value.getUnits().isElapsed();
            double minutes = value.convertUnits(elapsed ? TimeUnit.ELAPSED_MINUTES : TimeUnit.MINUTES,
                    source.getProjectProperties()).getDuration();
            return Double.isFinite(minutes) && minutes >= 0
                    ? invoke(getDuration, project, minutes, elapsed ? elapsedMinute : minute) : null;
        }

        private void restoreAssignmentFields(Object project, ProjectFile source) throws Exception {
            for (Object assignment : (Iterable<?>) invoke(getAssignments, project)) {
                var original = source.getResourceAssignments().getByUniqueID((int) invoke(assignmentUid, assignment));
                Object task = invoke(assignmentTask, assignment);
                if (original == null || task == null || !Objects.equals(original.getTaskUniqueID(), invoke(uid, task))) continue;
                Object resource = invoke(assignmentResource, assignment);
                Integer resourceId = resource == null ? null : (int) invoke(resourceUid, resource);
                if (!Objects.equals(original.getResourceUniqueID(), resourceId)) continue;
                restoreAssignmentBaseline(project, assignment, original);
                // Some SDK versions drop Resume and Stop for unstarted assignments.
                // Reuse the original dates only if the assignment interval still matches.
                if (!Objects.equals(asDate(original.getStart()), invoke(assignmentStart, assignment))
                        || !Objects.equals(asDate(original.getFinish()), invoke(assignmentFinish, assignment))) continue;
                restoreDate(assignment, original.getResume(), assignmentResume, setAssignmentResume);
                restoreDate(assignment, original.getStop(), assignmentStop, setAssignmentStop);
            }
        }

        private void restoreAssignmentBaseline(Object project, Object assignment, ResourceAssignment original) throws Exception {
            var start = original.getBaselineStart();
            var finish = original.getBaselineFinish();
            if (start == null && finish == null) return;
            Object baselines = invoke(getAssignmentBaselines, assignment);
            Object baseline = invoke(getBaselineByType, baselines, defaultBaseline);
            if (baseline != null) {
                restoreDate(baseline, start, baselineStart, setBaselineStart);
                restoreDate(baseline, finish, baselineFinish, setBaselineFinish);
                return;
            }
            // On repeat saves Aspose may omit a zero-work milestone baseline. Restore
            // that original marker only; don't reconstruct missing work or cost history.
            var task = original.getTask();
            if (task == null || !task.getMilestone() || start == null || !start.equals(finish)
                    || (original.getBaselineWork() != null && original.getBaselineWork().getDuration() != 0)
                    || (original.getBaselineCost() != null && original.getBaselineCost().doubleValue() != 0)
                    || !original.getRawTimephasedBaselineWork(0).isEmpty()
                    || !original.getRawTimephasedBaselineCost(0).isEmpty()) return;
            baseline = construct(assignmentBaseline);
            invoke(setBaselineNumber, baseline, defaultBaseline);
            invoke(setBaselineStart, baseline, asDate(start));
            invoke(setBaselineFinish, baseline, asDate(finish));
            invoke(setBaselineWork, baseline, invoke(getDuration, project, 0.0, minute));
            invoke(setBaselineCost, baseline, BigDecimal.ZERO);
            invoke(addAssignmentBaseline, baselines, baseline);
        }

        private void restoreDate(Object item, LocalDateTime original, Method getter, Method setter) throws Exception {
            if (original == null) return;
            Date current = (Date) invoke(getter, item);
            if (current == null || current.getTime() < FIRST_REAL_DATE) invoke(setter, item, asDate(original));
        }

        private static Date asDate(LocalDateTime timestamp) {
            return timestamp == null ? null : Date.from(timestamp.toInstant(ZoneOffset.UTC));
        }

        private int mutate(Object project, ProjectFile source, Task sourceTask, Change change, Schedule days,
                DurationDelta duration, Integer styleViewUid) throws Exception {
            Object root = invoke(getRoot, project);
            Object top = invoke(children, root);
            Object task;
            int taskUid;
            if (change.op() == Operation.ADD) {
                // In None even task IDs are not initialized. Manual initializes the new task only.
                invoke(setMode, project, manual);
                task = invoke(add, top, change.name());
                taskUid = (int) invoke(uid, task);
                if (taskUid <= 0 || source.getTaskByUniqueID(taskUid) != null || (int) invoke(id, task) <= 0
                        || !root.equals(invoke(parent, task)) || (int) invoke(outlineLevel, task) != 1) {
                    throw fail(Code.MPP_WRITE_FAILED);
                }
            } else {
                task = invoke(byUid, top, change.uid());
                if (task == null || (int) invoke(uid, task) != change.uid()) throw fail(Code.MPP_WRITE_TASK);
                taskUid = change.uid();
                boolean deletion = change.op() == Operation.DELETE;
                Code blocked = deletion ? Code.MPP_WRITE_DELETE_BLOCKED : Code.MPP_WRITE_TASK;
                if ((boolean) invoke(isSubproject, task) || (boolean) invoke(isExternal, task)
                        || present(invoke(externalProject, task)) || present(invoke(subprojectName, task))) throw fail(blocked);
                boolean summary = (boolean) invoke(isSummary, task) || !((List<?>) invoke(children, task)).isEmpty();
                if (summary && (deletion || change.hasScheduleOrProgress())) throw fail(blocked);
                if (deletion && !((List<?>) invoke(successors, task)).isEmpty()) throw fail(blocked);
            }
            // Never request global recalculation or reflow of existing tasks.
            invoke(setMode, project, none);
            if (change.op() == Operation.DELETE) {
                invoke(delete, task);
                return taskUid;
            }
            applyScalars(project, source, sourceTask, task, change, days, duration, styleViewUid);
            return taskUid;
        }

        private void applyScalars(Object project, ProjectFile source, Task sourceTask, Object task, Change change,
                                  Schedule days, DurationDelta duration, Integer styleViewUid) throws Exception {
            boolean manualTask = (days.start() != null || days.finish() != null)
                    && (sourceTask == null ? (boolean) invoke(nullableToBoolean, null, invoke(isManual, task))
                            : sourceTask.getTaskMode() == TaskMode.MANUALLY_SCHEDULED);
            if (duration != null) {
                // None does not calculate dependent values. Adjust only this task's duration when necessary.
                Object value = invoke(getDuration, project, duration.minutes(), duration.elapsed() ? elapsedMinute : minute);
                if (duration.keepUnits()) value = invoke(convertDuration, value, invoke(durationFormat, task));
                invoke(manualTask ? setManualDuration : setDuration, task, value);
            } else if (manualTask && sourceTask != null) {
                // Changing a manual date can expose a duration that the SDK loaded as unset.
                Object value = timeDuration(project, source, sourceTask.getManualDuration());
                if (value != null) invoke(setManualDuration, task, value);
            }
            if (change.op() == Operation.EDIT && change.name() != null) invoke(setName, task, change.name());
            if (days.start() != null) {
                // An old text date overrides a numeric manual date in the MPP writer.
                if (manualTask) invoke(setStartText, task, (Object) null);
                invoke(manualTask ? setManualStart : setStart, task, asDate(days.start()));
            }
            if (days.finish() != null) {
                if (manualTask) invoke(setFinishText, task, (Object) null);
                invoke(manualTask ? setManualFinish : setFinish, task, asDate(days.finish()));
            }
            if (change.progress() != null) invoke(setProgress, task, change.progress());
            if (change.notes() != null) {
                invoke(setNotes, task, change.notes());
                // MPP persists an RTF note. Replace, rather than accidentally retaining, its previous formatting/text.
                invoke(setNotesRtf, task, change.notes().isEmpty() ? "" : rtf(change.notes()));
            }
            if (change.hasColors()) {
                new MppNativeStyles().apply(project, styleViewUid, (int) invoke(uid, task), change.fontColor(), change.backgroundColor());
            }
        }

        private void checkNativeLinks(Object project, Integer deleting) throws Exception {
            // The project's raw link collection is independent of filtered/collapsed task views.
            for (Object link : (List<?>) invoke(getLinks, project)) {
                if ((boolean) invoke(crossProjectLink, link)) {
                    throw fail(deleting == null ? Code.MPP_WRITE_UNSUPPORTED : Code.MPP_WRITE_DELETE_BLOCKED);
                }
                if (deleting != null) {
                    Object pred = invoke(predecessor, link);
                    if (pred == null || invoke(successor, link) == null || (int) invoke(uid, pred) == deleting) {
                        throw fail(Code.MPP_WRITE_DELETE_BLOCKED);
                    }
                }
            }
        }

        void save(Object project, OutputStream output) throws Exception {
            Object saveOptions = construct(options);
            invoke(setWriteViews, saveOptions, true);
            invoke(setWriteFilters, saveOptions, true);
            invoke(setWriteGroups, saveOptions, true);
            invoke(setClearVba, saveOptions, false);
            invoke(setWriteVba, saveOptions, false);
            invoke(setRemoveInvalidAssignments, saveOptions, false);
            invoke(save, project, output, saveOptions);
        }

        private static boolean present(Object value) { return value instanceof String s && !s.isBlank(); }

        private static Class<?> type(String name) throws ClassNotFoundException {
            return Class.forName("com.aspose.tasks." + name);
        }

        private static Object construct(Constructor<?> constructor, Object... values) throws Exception {
            try {
                return constructor.newInstance(values);
            } catch (InvocationTargetException error) {
                throw unwrap(error);
            }
        }

        private static Object invoke(Method method, Object target, Object... values) throws Exception {
            try {
                return method.invoke(target, values);
            } catch (InvocationTargetException error) {
                throw unwrap(error);
            }
        }

        private static Exception unwrap(InvocationTargetException error) {
            Throwable cause = error.getCause();
            if (cause instanceof Error severe) throw severe;
            return cause instanceof Exception exception ? exception : new UndeclaredThrowableException(cause);
        }
    }

    static String rtf(String notes) {
        StringBuilder out = new StringBuilder("{\\rtf1\\ansi\\deff0\\uc1 ");
        for (int i = 0; i < notes.length(); i++) {
            char c = notes.charAt(i);
            switch (c) {
                case '\\', '{', '}' -> out.append('\\').append(c);
                case '\r' -> {
                    if (i + 1 < notes.length() && notes.charAt(i + 1) == '\n') i++;
                    out.append("\\par ");
                }
                case '\n' -> out.append("\\par ");
                case '\t' -> out.append("\\tab ");
                default -> {
                    if (c < 32 || c > 126) out.append("\\u").append((short) c).append('?');
                    else out.append(c);
                }
            }
        }
        return out.append('}').toString();
    }
}
