package com.projectviewer.parser;

import com.fasterxml.jackson.databind.DeserializationFeature;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.time.DayOfWeek;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.regex.Pattern;
import org.mpxj.CalendarType;
import org.mpxj.CostRateTable;
import org.mpxj.CostRateTableEntry;
import org.mpxj.DayType;
import org.mpxj.Duration;
import org.mpxj.LocalTimeRange;
import org.mpxj.ProjectCalendar;
import org.mpxj.ProjectCalendarDays;
import org.mpxj.ProjectEntityWithUniqueID;
import org.mpxj.ProjectFile;
import org.mpxj.ProjectProperties;
import org.mpxj.Rate;
import org.mpxj.RecurringData;
import org.mpxj.Relation;
import org.mpxj.RelationType;
import org.mpxj.Resource;
import org.mpxj.ResourceAssignment;
import org.mpxj.ResourceType;
import org.mpxj.Task;
import org.mpxj.TaskMode;
import org.mpxj.TimeUnit;
import org.mpxj.WorkContour;

/** Independent MPXJ readback of a staged MPP. Checks the model below, not opaque MPP streams. */
public final class MppReadbackGuard {
    private static final long MAX_MPP_BYTES = 200L * 1024 * 1024;
    private static final int MAX_CHANGE_BYTES = 1024 * 1024;
    private static final Pattern DAY = Pattern.compile("[0-9]{4}-[0-9]{2}-[0-9]{2}");
    private static final Set<String> CHANGE_FIELDS = Set.of(
            "operation", "uid", "name", "start", "finish", "progress", "notes", "fontColor", "backgroundColor");
    private static final ObjectMapper JSON = new ObjectMapper().enable(
        DeserializationFeature.FAIL_ON_READING_DUP_TREE_KEY, DeserializationFeature.FAIL_ON_TRAILING_TOKENS);

    private MppReadbackGuard() { }

    public static void main(String[] args) {
        try {
            check(args.length == 5, "arguments");
            verify(Path.of(args[0]), Path.of(args[1]), Path.of(args[2]), Integer.parseInt(args[3]), Path.of(args[4]));
        } catch (LimitExceeded | OutOfMemoryError | StackOverflowError error) {
            System.err.println("MPP_RESOURCE_LIMIT");
            System.exit(4);
        } catch (Exception error) {
            // No exception text: parse errors can contain paths, task names, or other project data.
            System.err.println(diagnostic(error));
            System.exit(3);
        }
    }

    static String diagnostic(Exception error) {
        if (error instanceof LimitExceeded) return "MPP_RESOURCE_LIMIT";
        return error instanceof Mismatch mismatch && mismatch.group != null
            ? "MPP_WRITE_VERIFY_" + mismatch.group.name() : "MPP_WRITE_VERIFY";
    }

    static void verify(Path original, Path staged, Path request, int uid, Path output) throws Exception {
        check(Files.isRegularFile(request), "change file");
        byte[] bytes;
        try (var input = Files.newInputStream(request)) {
            bytes = input.readNBytes(MAX_CHANGE_BYTES + 1);
        }
        if (bytes.length > MAX_CHANGE_BYTES) throw new LimitExceeded();
        JsonNode requestJson = JSON.readTree(bytes);
        ProjectFile before = readMpp(original);
        verifyPrepared(original, before, staged, requestJson, uid, output);
    }

    /** Verifies a staged project when the caller already parsed the original. */
    static void verifyPrepared(Path original, ProjectFile before, Path staged, Path request, int uid, Path output)
            throws Exception {
        check(Files.isRegularFile(request), "change file");
        byte[] bytes;
        try (var input = Files.newInputStream(request)) {
            bytes = input.readNBytes(MAX_CHANGE_BYTES + 1);
        }
        if (bytes.length > MAX_CHANGE_BYTES) throw new LimitExceeded();
        verifyPrepared(original, before, staged, JSON.readTree(bytes), uid, output);
    }

    private static void verifyPrepared(Path original, ProjectFile before, Path staged, JsonNode requestJson,
            int uid, Path output) throws Exception {
        if (requestJson != null && "resource".equals(requestJson.path("scope").asText())) {
            MppResourceChange resourceChange;
            try {
                resourceChange = MppResourceChange.parse(requestJson);
            } catch (IOException error) {
                throw new Mismatch(Group.RESOURCE, "resource request", error);
            }
            ProjectFile after;
            try {
                after = readMpp(staged);
            } catch (LimitExceeded error) {
                throw error;
            } catch (Exception error) {
                throw new Mismatch(Group.READ, "staged MPP read", error);
            }
            verifyResourceMutation(original, before, staged, after, resourceChange, uid);
            try (var stream = new java.io.BufferedOutputStream(
                    Files.newOutputStream(output, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE), 64 * 1024)) {
                MppParser.writeProjectJson(staged, after, stream);
            }
            return;
        }
        Change change = Change.parse(requestJson);
        ProjectFile after;
        try {
            after = readMpp(staged);
        } catch (LimitExceeded error) {
            throw error;
        } catch (Exception error) {
            throw new Mismatch(Group.READ, "staged MPP read", error);
        }
        verify(original, before, staged, after, change, uid);
        // A fresh output path also prevents accidentally overwriting either input via an alias.
        try (var stream = new java.io.BufferedOutputStream(
                Files.newOutputStream(output, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE), 64 * 1024)) {
            MppParser.writeProjectJson(staged, after, stream);
        }
    }

    private static ProjectFile readMpp(Path input) throws Exception {
        check(Files.isRegularFile(input), "MPP file");
        if (Files.size(input) > MAX_MPP_BYTES) throw new LimitExceeded();
        return MppParser.readProject(input);
    }

    enum Operation { ADD, EDIT, DELETE }

    record Change(Operation operation, Integer uid, String name, LocalDate start, LocalDate finish,
                  Integer progress, String notes, String fontColor, String backgroundColor,
                  MppTaskOptions options, Change child) {
        static Change parse(JsonNode json) throws IOException {
            return parse(json, false);
        }

        private static Change parse(JsonNode json, boolean nested) throws IOException {
            check(json != null && json.isObject(), "change object");
            for (var fields = json.fieldNames(); fields.hasNext();) {
                String field = fields.next();
                check(CHANGE_FIELDS.contains(field) || MppTaskOptions.FIELDS.contains(field), "change field");
            }
            Operation operation = switch (Objects.toString(text(json, "operation"), "")) {
                case "add" -> Operation.ADD;
                case "edit" -> Operation.EDIT;
                case "delete" -> Operation.DELETE;
                default -> throw new IOException("change operation");
            };
            MppTaskOptions options = MppTaskOptions.parse(json, operation == Operation.ADD, operation == Operation.EDIT);
            check(!nested || operation == Operation.ADD && !options.isSummary() && options.parentUid() == null,
                "summary child fields");
            Integer uid = integer(json, "uid");
            String name = text(json, "name");
            LocalDate start = date(json, "start"), finish = date(json, "finish");
            Integer progress = integer(json, "progress");
            String notes = text(json, "notes");
            String fontColor = color(json, "fontColor");
            String backgroundColor = color(json, "backgroundColor");
            check(name == null || !name.isBlank(), "change name");
            check(progress == null || progress >= 0 && progress <= 100, "change progress");
            check(start == null || finish == null || !finish.isBefore(start), "change date order");
            boolean hasFields = name != null || start != null || finish != null || progress != null || notes != null
                || fontColor != null || backgroundColor != null;
            if (operation == Operation.ADD) {
                check(uid == null && name != null && (options.isSummary()
                    ? start == null && finish == null && progress == null
                    : start != null && finish != null && progress != null), "add fields");
            } else {
                check(uid != null && uid > 0 && (hasFields || options.hasChanges()) == (operation == Operation.EDIT),
                    "edit/delete fields");
            }
            Change child = options.child() == null ? null : parse(options.child(), true);
            return new Change(operation, uid, name, start, finish, progress, notes, fontColor, backgroundColor, options, child);
        }

        private static String color(JsonNode json, String key) throws IOException {
            String value = text(json, key);
            if (value == null) return null;
            check(MppNativeStyles.isValidColorValue(value), "change color");
            return MppNativeStyles.normalizeColor(value);
        }

        private static String text(JsonNode json, String key) throws IOException {
            JsonNode value = json.get(key);
            if (value == null) return null;
            check(value.isTextual() && value.textValue().indexOf('\0') < 0, "change text");
            return value.textValue();
        }

        private static Integer integer(JsonNode json, String key) throws IOException {
            JsonNode value = json.get(key);
            if (value == null) return null;
            check(value.isIntegralNumber() && value.canConvertToInt(), "change integer");
            return value.intValue();
        }

        private static LocalDate date(JsonNode json, String key) throws IOException {
            String value = text(json, key);
            if (value == null) return null;
            check(DAY.matcher(value).matches(), "change date");
            try {
                LocalDate date = LocalDate.parse(value);
                check(date.getYear() > 0, "change year");
                return date;
            } catch (DateTimeParseException error) {
                throw new IOException("change date");
            }
        }

        boolean dates() { return start != null || finish != null; }
        boolean schedule() { return dates() || progress != null; }

        boolean moves(Task task) {
            return operation == Operation.EDIT && task != null && options.parentUid() != null
                && MppTaskOptions.parentUid(task) != options.parentUid();
        }
    }

    static void verify(ProjectFile before, ProjectFile after, Change change, int uid) throws IOException {
        verify(null, before, null, after, change, uid);
    }

    static void verify(Path original, ProjectFile before, Path staged, ProjectFile after, Change change, int uid)
            throws IOException {
        check(uid > 0 && (change.operation == Operation.ADD || Objects.equals(change.uid, uid)), "changed UID");
        check(before.getIgnoredErrors().isEmpty(), "incomplete original MPP read");
        if (!after.getIgnoredErrors().isEmpty()) throw new Mismatch(Group.READ, "incomplete staged MPP read", null);

        boolean moves = change.moves(before.getTaskByUniqueID(uid));
        verifyGroup(Group.PROJECT, () -> {
            verifyProject(before.getProjectProperties(), after.getProjectProperties(), change, moves);
            return null;
        });
        TaskScope tasks = verifyGroup(Group.TASK, () -> verifyTasks(before, after, change, uid));
        verifyGroup(Group.TASK, () -> {
            verifyTaskColors(original, before, staged, after, tasks, change, uid);
            return null;
        });
        verifyGroup(Group.DEPENDENCY, () -> {
            Integer deleting = change.operation == Operation.DELETE ? uid : null;
            verifyLinks(before, after, tasks, deleting);
            return null;
        });
        var resources = verifyGroup(Group.RESOURCE,
            () -> MppReadbackResources.resolve(before, after, tasks.relationEdits));
        boolean placeholderCalendar = verifyGroup(Group.CALENDAR, () -> verifyCalendars(before, after, resources.addedUids()));
        Set<Integer> affectedResources = verifyGroup(Group.ASSIGNMENT,
            () -> verifyAssignments(before, after, tasks, uid, change, resources));
        verifyGroup(Group.RESOURCE, () -> {
            verifyResources(before, after, affectedResources, placeholderCalendar, resources.addedUids());
            return null;
        });
    }

    @FunctionalInterface
    private interface Verification<T> {
        T run() throws IOException;
    }

    private static <T> T verifyGroup(Group group, Verification<T> verification) throws IOException {
        try {
            return verification.run();
        } catch (IOException error) {
            throw new Mismatch(group, error.getMessage(), error);
        }
    }

    private static void verifyProject(ProjectProperties original, ProjectProperties staged, Change change, boolean moves)
            throws IOException {
        check(original.getMppFileType() != null, "missing MPP file type");
        same(original.getMppFileType(), staged.getMppFileType(), "MPP file type");
        same(projectSettings(original), projectSettings(staged), "project settings or baseline");
        if (change.operation == Operation.EDIT && !change.dates() && !moves) {
            same(fields(original.getStartDate(), original.getFinishDate()),
                fields(staged.getStartDate(), staged.getFinishDate()), "project start/finish");
            if (!change.schedule()) same(projectTotals(original), projectTotals(staged), "project totals");
        }
    }

    record TaskScope(Map<Integer, Task> before, Map<Integer, Task> after, Set<Integer> rollups,
                     Map<Integer, MppTaskOptions> relationEdits) { }

    private static TaskScope verifyTasks(ProjectFile before, ProjectFile after, Change change, int uid) throws IOException {
        boolean add = change.operation == Operation.ADD;
        boolean edit = change.operation == Operation.EDIT;
        boolean delete = change.operation == Operation.DELETE;
        boolean summaryAdd = change.options.isSummary();
        int parent = Objects.requireNonNullElse(change.options.parentUid(), 0);
        // The raw MPXJ container includes the project summary, null rows, and tasks omitted from UI JSON.
        var oldTasks = index(before.getTasks());
        var newTasks = index(after.getTasks());
        Task oldTask = oldTasks.get(uid), newTask = newTasks.get(uid);
        check((oldTask == null) == add && (newTask == null) == delete, "changed task presence");
        Set<Integer> expected = new HashSet<>(oldTasks.keySet());
        if (add) expected.add(uid);
        if (delete) expected.remove(uid);

        Integer childUid = change.options.childUid();
        if (change.child != null) {
            var additions = new HashSet<>(newTasks.keySet());
            additions.removeAll(expected);
            check(additions.size() == 1, "new summary child UID");
            childUid = additions.iterator().next();
            check(childUid > 0, "new summary child UID");
            expected.add(childUid);
        }
        same(expected, newTasks.keySet(), "task UIDs");
        Task oldChild = childUid == null ? null : oldTasks.get(childUid);
        Task newChild = childUid == null ? null : newTasks.get(childUid);
        boolean moves = change.moves(oldTask);
        Integer movedUid = moves ? Integer.valueOf(uid) : change.options.childUid();
        Set<Integer> omittedBefore = new HashSet<>(), omittedAfter = new HashSet<>();
        if (movedUid != null) {
            omittedBefore.add(movedUid);
            omittedAfter.add(movedUid);
        }
        if (delete) omittedBefore.add(uid);
        if (add) omittedAfter.add(uid);
        if (change.child != null) omittedAfter.add(childUid);
        same(outline(before, oldTasks, omittedBefore), outline(after, newTasks, omittedAfter), "task outline");

        Set<Integer> oldAncestors = oldTask == null ? Set.of() : ancestors(before, oldTasks, oldTask);
        Set<Integer> newAncestors = newTask == null ? Set.of() : ancestors(after, newTasks, newTask);
        if (delete || edit && (change.schedule() || change.options.parentUid() != null)) {
            requireLeaf(oldTask, oldTasks);
        }
        if (add && !summaryAdd || edit && change.options.parentUid() != null) {
            if (parent != 0) {
                Task destination = oldTasks.get(parent);
                check(destination != null && !destination.getNull()
                    && (destination.getSummary() || destination.hasChildTasks()), "destination must be an existing summary");
            }
            verifyLocation(newTask, parent);
            requireLeaf(newTask, newTasks);
        }
        if (add) verifyNewTask(after, newTask, change);

        Set<Integer> rollups = new HashSet<>();
        if (!edit || change.schedule() || moves) {
            rollups.addAll(oldAncestors);
            rollups.addAll(newAncestors);
            // The project summary can be represented separately from the outline.
            if (oldTasks.containsKey(0)) rollups.add(0);
        }
        if (summaryAdd) {
            verifyLocation(newTask, 0);
            check(newChild != null && newTask.getChildTasks().size() == 1
                && newTask.getChildTasks().get(0) == newChild, "summary must have exactly the requested child");
            rollups.addAll(ancestors(after, newTasks, newChild));
            verifyLocation(newChild, uid);
            requireLeaf(newChild, newTasks);
            if (change.child == null) {
                check(oldChild != null, "missing existing summary child");
                rollups.addAll(ancestors(before, oldTasks, oldChild));
                requireLeaf(oldChild, oldTasks);
                checkDates(oldChild);
            } else {
                verifyNewTask(after, newChild, change.child);
            }
        }

        Task leaving = delete || moves ? oldTask : oldChild;
        Integer formerParent = leaving == null ? null : leaving.getParentTaskUniqueID();
        boolean rescheduled = delete || add && !summaryAdd && parent == 0 || change.schedule() && edit;
        var original = before.getProjectProperties();
        var staged = after.getProjectProperties();
        for (var entry : oldTasks.entrySet()) {
            int taskUid = entry.getKey();
            if (delete && taskUid == uid) continue;
            Task a = entry.getValue(), b = newTasks.get(taskUid);
            if (!Objects.equals(movedUid, taskUid)) {
                same(fields(a.getParentTaskUniqueID(), a.getOutlineLevel()),
                    fields(b.getParentTaskUniqueID(), b.getOutlineLevel()), "task parent or outline level");
            }
            boolean lostLastChild = taskUid != 0 && Objects.equals(formerParent, taskUid)
                && a.getSummary() && a.getChildTasks().size() == 1 && b.getChildTasks().isEmpty()
                && !hasDeclaredChildren(b, newTasks);
            verifyTask(a, b, edit && taskUid == uid ? change : null, rescheduled, rollups.contains(taskUid),
                lostLastChild, Objects.equals(movedUid, taskUid), original, staged);
        }

        Map<Integer, MppTaskOptions> relationEdits = new HashMap<>();
        if (!delete) relationEdits.put(uid, change.options);
        if (change.child != null) relationEdits.put(childUid, change.child.options);
        return new TaskScope(oldTasks, newTasks, Set.copyOf(rollups), Map.copyOf(relationEdits));
    }

    private static void verifyTaskColors(
            Path original, ProjectFile before, Path staged, ProjectFile after,
            TaskScope tasks, Change change, int uid) throws IOException {
        Map<Integer, MppParser.TaskStyle> beforeStyles = MppParser.extractTaskStyles(original, before);
        Map<Integer, MppParser.TaskStyle> afterStyles = MppParser.extractTaskStyles(staged, after);

        for (Integer taskUid : tasks.before.keySet()) {
            if (change.operation == Operation.DELETE && taskUid == uid) continue;
            MppParser.TaskStyle oldStyle = beforeStyles.get(taskUid);
            MppParser.TaskStyle newStyle = afterStyles.get(taskUid);
            if (change.operation == Operation.EDIT && taskUid == uid) {
                verifyEditedTaskStyle(oldStyle, newStyle, change.fontColor, change.backgroundColor);
            } else {
                same(oldStyle == null ? null : oldStyle.fontColor(),
                        newStyle == null ? null : newStyle.fontColor(), "unchanged task font color");
                same(oldStyle == null ? null : oldStyle.backgroundColor(),
                        newStyle == null ? null : newStyle.backgroundColor(), "unchanged task background color");
            }
        }
        if (change.operation == Operation.ADD) {
            verifyEditedTaskStyle(null, afterStyles.get(uid), change.fontColor, change.backgroundColor);
        }
    }

    private static void verifyEditedTaskStyle(
            MppParser.TaskStyle oldStyle, MppParser.TaskStyle newStyle,
            String fontChange, String bgChange) throws IOException {
        String expectedFont = fontChange == null
                ? (oldStyle == null ? null : oldStyle.fontColor())
                : (fontChange.isEmpty() ? null : fontChange);
        String expectedBg = bgChange == null
                ? (oldStyle == null ? null : oldStyle.backgroundColor())
                : (bgChange.isEmpty() ? null : bgChange);
        same(expectedFont, newStyle == null ? null : newStyle.fontColor(), "task font color");
        same(expectedBg, newStyle == null ? null : newStyle.backgroundColor(), "task background color");
    }

    private static Set<Integer> ancestors(ProjectFile project, Map<Integer, Task> tasks, Task task) throws IOException {
        Set<Integer> ancestors = new HashSet<>();
        for (Task node = task; ; ) {
            check(!node.getNull() && isEmbedded(node), "null or external task or ancestor");
            Integer parentUid = node.getParentTaskUniqueID();
            if (parentUid == null) {
                check(node.getParentTask() == null && project.getChildTasks().contains(node), "missing task from project root");
                return ancestors;
            }
            Task parent = tasks.get(parentUid);
            check(parent != null && parent != task && ancestors.add(parentUid) && node.getParentTask() == parent
                && parent.getChildTasks().contains(node), "task parent chain");
            node = parent;
        }
    }

    private static boolean hasDeclaredChildren(Task task, Map<Integer, Task> tasks) {
        return tasks.values().stream().anyMatch(child -> Objects.equals(task.getUniqueID(), child.getParentTaskUniqueID()));
    }

    private static void requireLeaf(Task task, Map<Integer, Task> tasks) throws IOException {
        check(!task.getSummary() && !task.hasChildTasks() && !hasDeclaredChildren(task, tasks), "leaf required");
    }

    private static void verifyLocation(Task task, int parentUid) throws IOException {
        same(parentUid, MppTaskOptions.parentUid(task), "requested task parent");
        Task parent = task.getParentTask();
        if (parentUid == 0) {
            check(parent == null || parent.getParentTask() == null, "new task project root");
            check(task.getOutlineLevel() == null || task.getOutlineLevel() == 1, "top-level task outline level");
        } else {
            Integer level = parent == null ? null : parent.getOutlineLevel();
            check(level != null && level > 0 && level < Integer.MAX_VALUE, "parent outline level");
            same(level + 1, task.getOutlineLevel(), "requested task outline level");
        }
    }

    private static boolean verifyCalendars(ProjectFile before, ProjectFile after, Set<Integer> addedResources) throws IOException {
        same(calendarUid(before.getBaselineCalendar()), calendarUid(after.getBaselineCalendar()), "baseline calendar selection");
        var calendars = index(before.getCalendars());
        var stagedCalendars = index(after.getCalendars());
        var generated = new HashMap<Integer, Resource>();
        for (int uid : addedResources) {
            Resource resource = after.getResourceByUniqueID(uid);
            Integer calendar = resource.getCalendarUniqueID();
            if (calendar == null || Objects.equals(calendar, after.getProjectProperties().getDefaultCalendarUniqueID())) continue;
            var row = stagedCalendars.get(calendar);
            check(row != null && generated.putIfAbsent(calendar, resource) == null
                    && inheritedResourceCalendar(after, row, resource) && Objects.equals(row.getName(), resource.getName()),
                "new resource calendar rules");
        }
        Set<Integer> ids = new HashSet<>(calendars.keySet());
        ids.addAll(stagedCalendars.keySet());
        boolean placeholderCalendar = false;
        for (int id : ids) {
            ProjectCalendar a = calendars.get(id), b = stagedCalendars.get(id);
            if (generated.containsKey(id)) {
                if (a == null) continue;
                // The MPP writer can reuse the unused personal calendar's numeric slot.
                check(!placeholderCalendar && isPlaceholderCalendar(before, a, after, generated.get(id)), "reused calendar UID");
                placeholderCalendar = true;
            } else if (a != null && b != null) {
                same(calendar(a), calendar(b), "calendar rules");
            } else {
                check(!placeholderCalendar && (a == null ? isPlaceholderCalendar(after, b, before, null)
                    : isPlaceholderCalendar(before, a, after, null)), "calendar UIDs");
                placeholderCalendar = true;
            }
        }
        return placeholderCalendar;
    }

    private static boolean isPlaceholderCalendar(ProjectFile project, ProjectCalendar c, ProjectFile other, Resource otherOwner) {
        // Some MPPs store a fully inherited personal calendar for the unassigned resource row.
        Resource owner = project.getResourceByUniqueID(0), counterpart = other.getResourceByUniqueID(0);
        return isUnusedPlaceholder(project, owner) && isUnusedPlaceholder(other, counterpart)
            && counterpart.getCalendarUniqueID() == null && inheritedResourceCalendar(project, c, owner)
            && !calendarInUse(other, c.getUniqueID(), otherOwner);
    }

    private static boolean inheritedResourceCalendar(ProjectFile project, ProjectCalendar c, Resource owner) {
        ProjectCalendar parent = project.getDefaultCalendar();
        int uid = c.getUniqueID();
        if (!Objects.equals(owner.getCalendarUniqueID(), uid) || c.getType() != CalendarType.RESOURCE
                || !c.getPersonal() || parent == null || c.getParent() != parent || c.getDefault()
                || !calendarUnits(c).equals(calendarUnits(parent)) || !c.getCalendarExceptions().isEmpty()
                || !c.getWorkWeeks().isEmpty() || calendarInUse(project, uid, owner)) return false;
        for (DayOfWeek day : DayOfWeek.values()) {
            if (c.getCalendarDayType(day) != DayType.DEFAULT || c.getCalendarHours(day) != null) return false;
        }
        return true;
    }

    private static boolean isUnusedPlaceholder(ProjectFile project, Resource r) {
        return r != null && text(r.getName()).isEmpty() && r.getType() == ResourceType.WORK
            && !r.getNull() && !r.getGeneric() && r.getActive() && !r.getBudget() && r.getParentResourceUniqueID() == null
            && project.getResourceAssignments().stream().noneMatch(a -> Objects.equals(a.getResourceUniqueID(), 0));
    }

    private static boolean calendarInUse(ProjectFile project, int uid, Resource owner) {
        var properties = project.getProjectProperties();
        return Objects.equals(properties.getDefaultCalendarUniqueID(), uid)
            || Objects.equals(properties.getActivityDefaultCalendarUniqueID(), uid)
            || Objects.equals(calendarUid(project.getBaselineCalendar()), uid)
            || project.getTasks().stream().anyMatch(t -> Objects.equals(t.getCalendarUniqueID(), uid))
            || project.getResources().stream().anyMatch(r -> r != owner && Objects.equals(r.getCalendarUniqueID(), uid))
            || project.getCalendars().stream().anyMatch(c -> Objects.equals(c.getParentUniqueID(), uid));
    }

    private static Integer calendarUid(ProjectCalendar calendar) { return calendar == null ? null : calendar.getUniqueID(); }

    private static void verifyResourceMutation(
            Path original, ProjectFile before, Path staged, ProjectFile after, MppResourceChange change, int uid)
            throws IOException {
        check(uid > 0 && (change.operation() == MppResourceChange.Operation.ADD || change.uids().contains(uid)), "changed resource UID");
        check(before.getIgnoredErrors().isEmpty(), "incomplete original MPP read");
        if (!after.getIgnoredErrors().isEmpty()) throw new Mismatch(Group.READ, "incomplete staged MPP read", null);
        same(projectSettings(before.getProjectProperties()), projectSettings(after.getProjectProperties()), "project settings");
        same(projectTotals(before.getProjectProperties()), projectTotals(after.getProjectProperties()), "project totals");
        var oldTasks = index(before.getTasks());
        var newTasks = index(after.getTasks());
        same(oldTasks.keySet(), newTasks.keySet(), "task UIDs");
        same(outline(before, oldTasks, Set.of()), outline(after, newTasks, Set.of()), "task outline");
        for (var entry : oldTasks.entrySet()) {
            Task b = newTasks.get(entry.getKey());
            same(taskFields(entry.getValue(), before.getProjectProperties()), taskFields(b, after.getProjectProperties()), "unrelated task fields");
            same(taskTotals(entry.getValue(), before.getProjectProperties(), false),
                    taskTotals(b, after.getProjectProperties(), false), "unrelated task totals");
            same(baseline(entry.getValue(), before.getProjectProperties()), baseline(b, after.getProjectProperties()), "unrelated task baseline");
        }
        Map<Integer, MppParser.TaskStyle> beforeStyles = MppParser.extractTaskStyles(original, before);
        Map<Integer, MppParser.TaskStyle> afterStyles = MppParser.extractTaskStyles(staged, after);
        for (Integer taskUid : oldTasks.keySet()) {
            MppParser.TaskStyle oldStyle = beforeStyles.get(taskUid);
            MppParser.TaskStyle newStyle = afterStyles.get(taskUid);
            same(oldStyle == null ? null : oldStyle.fontColor(),
                    newStyle == null ? null : newStyle.fontColor(), "unchanged task font color");
            same(oldStyle == null ? null : oldStyle.backgroundColor(),
                    newStyle == null ? null : newStyle.backgroundColor(), "unchanged task background color");
        }
        same(links(before, oldTasks, null), links(after, newTasks, null), "dependency topology or lag");
        same(calendarMap(before), calendarMap(after), "calendar rules");

        var oldResources = index(before.getResources());
        var newResources = index(after.getResources());
        var expected = new HashSet<>(oldResources.keySet());
        if (change.operation() == MppResourceChange.Operation.ADD) {
            check(!oldResources.containsKey(uid) && newResources.containsKey(uid), "new resource UID");
            expected.add(uid);
        } else if (change.operation() == MppResourceChange.Operation.DELETE) {
            expected.removeAll(change.uids());
        }
        same(expected, newResources.keySet(), "resource UIDs");
        for (var entry : oldResources.entrySet()) {
            Resource old = entry.getValue(), next = newResources.get(entry.getKey());
            if (change.operation() == MppResourceChange.Operation.DELETE && change.uids().contains(entry.getKey())) {
                check(next == null, "deleted resource survived");
                continue;
            }
            check(next != null, "resource missing");
            boolean edited = change.operation() == MppResourceChange.Operation.EDIT && change.uids().contains(entry.getKey());
            same(edited ? stableResourceFields(old, before.getProjectProperties()) : resourceFields(old, before.getProjectProperties(), false),
                    edited ? stableResourceFields(next, after.getProjectProperties()) : resourceFields(next, after.getProjectProperties(), false),
                    "resource fields");
            if (!edited) same(resourceTotals(old, before.getProjectProperties()), resourceTotals(next, after.getProjectProperties()), "resource totals");
            if (edited) verifyRequestedResourceFields(next, change);
        }
        if (change.operation() == MppResourceChange.Operation.ADD) {
            Resource added = newResources.get(uid);
            check(added != null && added.getType() == ResourceType.WORK && added.getActive() && !added.getNull()
                    && !added.getGeneric() && !added.getBudget() && added.getParentResourceUniqueID() == null, "new resource defaults");
            verifyRequestedResourceFields(added, change);
        }
        verifyResourceAssignments(before, after, change);
    }

    private static Map<Integer, List<Object>> calendarMap(ProjectFile project) throws IOException {
        var result = new HashMap<Integer, List<Object>>();
        for (ProjectCalendar calendar : project.getCalendars()) {
            check(calendar.getUniqueID() != null && result.putIfAbsent(calendar.getUniqueID(), calendar(calendar)) == null,
                    "calendar UID");
        }
        return result;
    }

    private static List<Object> stableResourceFields(Resource r, ProjectProperties p) {
        var values = new ArrayList<>(resourceFields(r, p, false));
        for (int index : List.of(0, 1, 11, 17, 19)) values.set(index, null);
        return values;
    }

    private static void verifyRequestedResourceFields(Resource resource, MppResourceChange change) throws IOException {
        if (change.name() != null) same(change.name(), text(resource.getName()), "resource name");
        if (change.type() != null) same(ResourceType.valueOf(change.type().toUpperCase()), resource.getType(), "resource type");
        if (change.group() != null) same(change.group(), text(resource.getGroup()), "resource group");
        if (change.maxUnits() != null) same(change.maxUnits(), number(resource.getMaxUnits()), "resource max units");
        if (change.standardRate() != null) {
            check(resource.getStandardRate() != null && Math.abs(change.standardRate() - resource.getStandardRate().getAmount()) < 0.000001,
                    "resource standard rate");
        }
        if (change.rateUnit() != null) {
            check(resource.getStandardRate() != null && change.rateUnit().equalsIgnoreCase(resource.getStandardRate().getUnits().name())
                    || change.rateUnit().equalsIgnoreCase(rateUnit(resource.getStandardRate())), "resource rate unit");
        }
    }

    private static String rateUnit(Rate rate) {
        if (rate == null || rate.getUnits() == null) return "";
        return switch (rate.getUnits().name()) {
            case "MINUTES" -> "m"; case "HOURS" -> "h"; case "DAYS" -> "d"; case "WEEKS" -> "w";
            case "MONTHS" -> "mo"; case "YEARS" -> "y"; default -> rate.getUnits().name();
        };
    }

    private static void verifyResourceAssignments(ProjectFile before, ProjectFile after, MppResourceChange change)
            throws IOException {
        var oldAssignments = index(before.getResourceAssignments());
        var newAssignments = index(after.getResourceAssignments());
        var deleted = change.operation() == MppResourceChange.Operation.DELETE ? Set.copyOf(change.uids()) : Set.<Integer>of();
        for (var entry : oldAssignments.entrySet()) {
            ResourceAssignment old = entry.getValue(), next = newAssignments.get(entry.getKey());
            if (deleted.contains(old.getResourceUniqueID())) {
                check(next == null, "deleted resource assignment survived");
                continue;
            }
            check(next != null, "unrelated assignment missing");
            same(assignmentFields(old, before.getProjectProperties()), assignmentFields(next, after.getProjectProperties()), "assignment fields");
            same(assignmentActuals(old, before.getProjectProperties()), assignmentActuals(next, after.getProjectProperties()), "assignment actuals");
            same(fields(old.getStart(), old.getFinish(), amount(old.getWork(), before.getProjectProperties()), old.getResume(), old.getStop()),
                    fields(next.getStart(), next.getFinish(), amount(next.getWork(), after.getProjectProperties()), next.getResume(), next.getStop()),
                    "assignment schedule");
            check(sameRoundoffMoney(old.getCost(), next.getCost()), "assignment cost");
        }
        for (var entry : newAssignments.entrySet()) check(oldAssignments.containsKey(entry.getKey()), "unexpected assignment");
    }

    private static void verifyResources(ProjectFile before, ProjectFile after, Set<Integer> affectedResources,
                                        boolean placeholderCalendar, Set<Integer> addedUids) throws IOException {
        var original = before.getProjectProperties();
        var staged = after.getProjectProperties();
        var resources = index(before.getResources());
        var stagedResources = index(after.getResources());
        var expectedUids = new HashSet<>(resources.keySet());
        expectedUids.addAll(addedUids);
        same(expectedUids, stagedResources.keySet(), "resource UIDs");
        for (var entry : resources.entrySet()) {
            Resource a = entry.getValue(), b = stagedResources.get(entry.getKey());
            boolean omitCalendar = placeholderCalendar && entry.getKey() == 0;
            same(resourceFields(a, original, omitCalendar), resourceFields(b, staged, omitCalendar), "resource values");
            if (omitCalendar || !affectedResources.contains(entry.getKey())) {
                same(resourceTotals(a, original), resourceTotals(b, staged), "unaffected resource totals");
                if (omitCalendar) {
                    same(fields(number(a.getCost()), number(a.getRemainingCost())),
                        fields(number(b.getCost()), number(b.getRemainingCost())), "placeholder resource costs");
                } else {
                    check(sameRoundoffMoney(a.getCost(), b.getCost()) && sameRoundoffMoney(a.getRemainingCost(), b.getRemainingCost()),
                        "unaffected resource costs");
                }
            }
        }
    }

    private static boolean isEmbedded(Task task) {
        return !task.getExternalTask() && !task.getExternalProject() && text(task.getSubprojectFile()).isBlank()
            && task.getSubprojectGUID() == null && !task.getSubprojectReadOnly()
            && !nonzero(task.getSubprojectTaskID()) && !nonzero(task.getSubprojectTaskUniqueID())
            && !nonzero(task.getSubprojectTasksUniqueIDOffset());
    }

    private static boolean nonzero(Integer value) { return value != null && value != 0; }

    private static void verifyNewTask(ProjectFile after, Task task, Change change) throws IOException {
        // MPXJ 16.11 also uses the MPP14 outline-level short to infer this flag.
        // A new level-two leaf has no recurrence unless it has a real definition.
        check(task.getActive() && !task.getMilestone() && task.getRecurringTask() == null
                && (!task.getRecurring() || !task.getSummary() && levelTwo(task)), "new task must be normal and active");
        same(change.options.isSummary(), task.getSummary(), "new task summary flag");
        same(change.name, task.getName(), "new task name");
        same(notes(change.notes), notes(task.getNotes()), "new task notes");
        if (!change.options.isSummary()) {
            same(change.start, day(task.getStart()), "new task start");
            same(change.finish, day(task.getFinish()), "new task finish");
            same(change.progress.doubleValue(), number(task.getPercentageComplete()), "new task progress");
            checkDates(task);
        }
        ProjectProperties props = after.getProjectProperties();
        same(fields(null, null, "", "", "", NO_DURATION, NO_DURATION, 0.0, 0.0, 0.0, NO_DURATION),
            baseline(task, props), "new task baseline");
    }

    private static boolean levelTwo(Task task) { return Objects.equals(task.getOutlineLevel(), 2); }

    private static void verifyTask(Task a, Task b, Change change, boolean rescheduled, boolean rollup, boolean lostLastChild,
                                   boolean moved, ProjectProperties original, ProjectProperties staged) throws IOException {
        same(taskFields(a, original), taskFields(b, staged), "task fields");
        check(a.getRecurring() == b.getRecurring() || moved && a.getRecurringTask() == null && b.getRecurringTask() == null
                && a.getRecurring() == levelTwo(a) && b.getRecurring() == levelTwo(b), "unchanged recurrence flag");
        check(a.getSummary() == b.getSummary() || lostLastChild && !b.getSummary(), "task summary flag");
        check(rollup || a.getMilestone() == b.getMilestone(), "task milestone flag");
        check(rescheduled || rollup || a.getCritical() == b.getCritical(), "unchanged critical flag");
        boolean changesDates = change != null && change.dates();
        boolean changesSchedule = change != null && change.schedule();
        same(baseline(a, original), baseline(b, staged), "task baseline");
        same(change != null && change.name != null ? change.name : text(a.getName()), text(b.getName()), "task name");
        same(notes(change != null && change.notes != null ? change.notes : a.getNotes()), notes(b.getNotes()), "task notes");
        if (!rollup) {
            if (change != null && change.start != null) {
                same(change.start, day(b.getStart()), "edited start date");
            } else {
                same(fields(a.getStart(), text(a.getStartText())), fields(b.getStart(), text(b.getStartText())), "unchanged start");
            }
            if (change != null && change.finish != null) {
                same(change.finish, day(b.getFinish()), "edited finish date");
            } else {
                same(fields(a.getFinish(), text(a.getFinishText())), fields(b.getFinish(), text(b.getFinishText())), "unchanged finish");
            }
            same(change != null && change.progress != null ? change.progress.doubleValue() : number(a.getPercentageComplete()),
                number(b.getPercentageComplete()), "task progress");
            // Manual edits affect the effective fields, not the independent automatic schedule.
            boolean preserveManualSchedule = changesSchedule && a.getTaskMode() == TaskMode.MANUALLY_SCHEDULED;
            if (!changesDates || preserveManualSchedule) {
                same(fields(a.getScheduledStart(), a.getScheduledFinish()),
                    fields(b.getScheduledStart(), b.getScheduledFinish()), "unchanged scheduled dates");
            }
            if (changesDates) {
                checkDates(b);
                check(!b.getMilestone() || day(b.getStart()).equals(day(b.getFinish())), "milestone days");
            }
            if (!changesSchedule) {
                // MPXJ derives work splits from the current assignments; retaining the same
                // assignments must still retain their intervals and the derived splits.
                boolean resourcesChanged = change != null && change.options.resources() != null
                    && !assignedResourceUids(a).equals(assignedResourceUids(b));
                same(taskTotals(a, original, resourcesChanged), taskTotals(b, staged, resourcesChanged),
                    "unchanged task schedule and work totals");
            } else if (preserveManualSchedule) {
                same(duration(a.getScheduledDuration(), original), duration(b.getScheduledDuration(), staged),
                    "unchanged scheduled duration");
            }
        }
    }

    private static List<Object> taskFields(Task t, ProjectProperties p) {
        var recurringTask = t.getRecurringTask();
        return fields(t.getNull(), t.getActive(),
            t.getExternalTask(), t.getExternalProject(), text(t.getSubprojectFile()), t.getSubprojectGUID(), t.getSubprojectReadOnly(),
            t.getSubprojectTaskID(), t.getSubprojectTaskUniqueID(), t.getSubprojectTasksUniqueIDOffset(),
            recurring(recurringTask), recurringTask == null ? null : duration(recurringTask.getDuration(), p),
            t.getCalendarUniqueID(), t.getIgnoreResourceCalendar(), t.getTaskMode(), t.getType(), t.getEffortDriven(),
            t.getConstraintType(), t.getConstraintDate(), t.getSecondaryConstraintType(), t.getSecondaryConstraintDate(),
            t.getDeadline(), t.getPriority(), number(t.getFixedCost()), t.getFixedCostAccrual(), amount(t.getLevelingDelay(), p),
            number(t.getPhysicalPercentComplete()), number(t.getBudgetCost()), amount(t.getBudgetWork(), p));
    }

    private static Set<Integer> assignedResourceUids(Task task) {
        var result = new HashSet<Integer>();
        for (var assignment : task.getResourceAssignments()) {
            if (!unassigned(assignment)) result.add(assignment.getResourceUniqueID());
        }
        return result;
    }

    private static List<Object> taskTotals(Task t, ProjectProperties p, boolean resourcesChanged) {
        return fields(duration(t.getDuration(), p), duration(t.getScheduledDuration(), p), t.getEstimated(),
            resourcesChanged || t.getWorkSplits() == null ? List.of() : t.getWorkSplits(), amount(t.getWork(), p),
            amount(t.getOvertimeWork(), p), number(t.getCost()), t.getActualStart(), t.getActualFinish(),
            amount(t.getActualDuration(), p), amount(t.getRemainingDuration(), p), amount(t.getActualWork(), p),
            amount(t.getRemainingWork(), p), number(t.getActualCost()), number(t.getRemainingCost()),
            number(t.getPercentageWorkComplete()));
    }

    private static List<Object> baseline(Task t, ProjectProperties p) {
        return fields(t.getBaselineStart(), t.getBaselineFinish(), text(t.getBaselineStartText()), text(t.getBaselineFinishText()),
            text(t.getBaselineDurationText()), amount(t.getBaselineDuration(), p), amount(t.getBaselineWork(), p),
            number(t.getBaselineCost()), number(t.getBaselineFixedCost()), number(t.getBaselineBudgetCost()), amount(t.getBaselineBudgetWork(), p));
    }

    private static List<Object> projectSettings(ProjectProperties p) {
        return fields(p.getDefaultCalendarUniqueID(), text(p.getBaselineCalendarName()), p.getScheduleFrom(),
            p.getMinutesPerDay(), p.getMinutesPerWeek(), p.getDaysPerMonth(), p.getDefaultStartTime(), p.getDefaultEndTime(),
            p.getDefaultDurationUnits(), p.getDefaultWorkUnits(), p.getDefaultTaskType(), p.getNewTasksAreManual(),
            p.getHonorConstraints(), p.getStatusDate(), text(p.getCurrencySymbol()), p.getCurrencyDigits(),
            text(p.getProjectTitle()), text(p.getCompany()), text(p.getManager()), notes(p.getComments()),
            p.getBaselineDate(), p.getBaselineStart(), p.getBaselineFinish(), amount(p.getBaselineDuration(), p),
            amount(p.getBaselineWork(), p), number(p.getBaselineCost()), p.getBaselineForEarnedValue());
    }

    private static List<Object> projectTotals(ProjectProperties p) {
        return fields(duration(p.getDuration(), p), amount(p.getWork(), p), number(p.getCost()),
            p.getActualStart(), p.getActualFinish(), amount(p.getActualDuration(), p), amount(p.getActualWork(), p),
            number(p.getActualCost()), number(p.getPercentageComplete()));
    }

    private record Link(int from, int to, RelationType type, Span lag, String notes) { }

    private static void verifyLinks(ProjectFile before, ProjectFile after, TaskScope tasks, Integer deleting) throws IOException {
        var expected = links(before, tasks.before, deleting);
        var changed = new HashMap<Integer, List<MppTaskOptions.Predecessor>>();
        for (var entry : tasks.relationEdits.entrySet()) {
            var choices = entry.getValue().predecessors();
            if (choices != null) changed.put(entry.getKey(), choices);
        }
        if (!changed.isEmpty()) {
            var original = new HashMap<MppTaskOptions.Edge, Link>();
            for (var iterator = expected.entrySet().iterator(); iterator.hasNext();) {
                var entry = iterator.next();
                var link = entry.getKey();
                if (!changed.containsKey(link.to)) continue;
                check(entry.getValue() == 1 && original.putIfAbsent(new MppTaskOptions.Edge(link.from, link.to), link) == null,
                    "duplicate original predecessor");
                iterator.remove();
            }
            for (var entry : changed.entrySet()) {
                int target = entry.getKey();
                for (var request : entry.getValue()) {
                    var old = original.get(new MppTaskOptions.Edge(request.uid(), target));
                    RelationType type = request.type() != null ? request.type() : old != null ? old.type : RelationType.FINISH_START;
                    Span lag = request.lag() != null
                        ? amount(Duration.getInstance(request.lag(), request.lagUnit()), before.getProjectProperties())
                        : old != null ? old.lag : NO_DURATION;
                    expected.put(new Link(request.uid(), target, type, lag, old == null ? "" : old.notes), 1);
                }
            }
            var units = new HashMap<MppTaskOptions.Edge, TimeUnit>();
            for (var entry : changed.entrySet()) for (var request : entry.getValue()) {
                if (request.lag() != null && request.lag() != 0) {
                    units.put(new MppTaskOptions.Edge(request.uid(), entry.getKey()), request.lagUnit());
                }
            }
            for (var relation : after.getRelations()) {
                var from = relation.getPredecessorTask();
                var to = relation.getSuccessorTask();
                if (from == null || to == null || from.getUniqueID() == null || to.getUniqueID() == null) continue;
                var unit = units.get(new MppTaskOptions.Edge(from.getUniqueID(), to.getUniqueID()));
                if (unit != null) check(relation.getLag() != null && relation.getLag().getUnits() == unit, "edited lag unit");
            }
        }
        same(expected, links(after, tasks.after, null), "dependency topology or lag");
    }

    private static Map<Link, Integer> links(ProjectFile project, Map<Integer, Task> tasks, Integer deleting) throws IOException {
        Map<Link, Integer> result = new HashMap<>();
        for (Relation relation : project.getRelations()) {
            Task from = relation.getPredecessorTask(), to = relation.getSuccessorTask();
            check(from != null && tasks.get(from.getUniqueID()) == from && to != null && tasks.get(to.getUniqueID()) == to,
                "dependency endpoints");
            check(!Objects.equals(deleting, from.getUniqueID()), "deleted task had successors");
            if (Objects.equals(deleting, to.getUniqueID())) continue;
            var link = new Link(from.getUniqueID(), to.getUniqueID(), relation.getType(),
                amount(relation.getLag(), project.getProjectProperties()), notes(relation.getNotes()));
            result.merge(link, 1, Integer::sum);
        }
        return result;
    }

    private static Set<Integer> verifyAssignments(ProjectFile before, ProjectFile after, TaskScope tasks,
                                                   int uid, Change change, MppReadbackResources.Expected resources)
            throws IOException {
        var oldAssignments = index(before.getResourceAssignments());
        var newAssignments = index(after.getResourceAssignments());
        var original = before.getProjectProperties();
        var staged = after.getProjectProperties();
        Set<Integer> affected = new HashSet<>();
        var selected = new HashMap<Integer, Set<Integer>>();
        for (var entry : newAssignments.entrySet()) {
            var assignment = entry.getValue();
            Integer task = assignment.getTaskUniqueID(), resource = assignment.getResourceUniqueID();
            if (task != null && resources.edits(task) && !unassigned(assignment)) {
                check(resource != null && after.getResourceByUniqueID(resource) != null, "missing assigned resource");
                selected.computeIfAbsent(task, ignored -> new HashSet<>()).add(resource);
            }
        }
        for (var entry : resources.byTask().entrySet()) {
            same(entry.getValue(), selected.getOrDefault(entry.getKey(), Set.of()), "requested resource assignments");
        }
        for (var entry : oldAssignments.entrySet()) {
            ResourceAssignment a = entry.getValue(), b = newAssignments.get(entry.getKey());
            Integer task = a.getTaskUniqueID(), resource = a.getResourceUniqueID();
            boolean target = Objects.equals(task, uid);
            if (change.operation == Operation.DELETE && target) {
                check(b == null, "deleted task assignment survived");
                affected.add(resource);
                continue;
            }
            var wanted = task == null ? null : resources.byTask().get(task);
            if (wanted != null) {
                if (!unassigned(a) && !wanted.contains(resource)) {
                    check(b == null && !MppTaskOptions.hasHistory(a), "selected resource removal or history");
                    affected.add(resource);
                    continue;
                }
                if (b == null && !wanted.isEmpty() && MppReadbackResources.removablePlaceholder(a)) continue;
            }
            check(b != null && tasks.after.containsKey(b.getTaskUniqueID()), "assignment missing or dangling");
            same(assignmentFields(a, original), assignmentFields(b, staged), "assignment identity, values or baseline");
            boolean rollup = tasks.rollups.contains(task);
            if (!(rollup || target && change.dates())) {
                same(fields(a.getStart(), a.getFinish(), amount(a.getWork(), original)),
                    fields(b.getStart(), b.getFinish(), amount(b.getWork(), staged)), "assignment schedule or work");
                check(sameRoundoffMoney(a.getCost(), b.getCost()), "assignment total cost");
            }
            if (rollup || target && change.schedule()) {
                affected.add(resource);
            } else {
                same(fields(a.getResume(), a.getStop()), fields(b.getResume(), b.getStop()), "assignment resume or stop");
                same(assignmentActuals(a, original), assignmentActuals(b, staged), "assignment actuals");
                check(sameRoundoffMoney(a.getRemainingCost(), b.getRemainingCost()), "assignment remaining cost");
            }
        }
        var placeholders = new HashSet<Integer>();
        var addedPairs = new HashSet<MppTaskOptions.Edge>();
        for (var entry : newAssignments.entrySet()) {
            if (oldAssignments.containsKey(entry.getKey())) continue;
            ResourceAssignment a = entry.getValue();
            Integer task = a.getTaskUniqueID(), resource = a.getResourceUniqueID();
            check(task != null && tasks.after.containsKey(task), "new assignment missing task");
            boolean newTask = !tasks.before.containsKey(task);
            var wanted = resources.byTask().get(task);
            if (unassigned(a)) {
                check((newTask || wanted != null && wanted.isEmpty()) && (wanted == null || wanted.isEmpty())
                    && placeholders.add(task) && defaultUnassigned(a, staged) && !MppTaskOptions.hasHistory(a),
                    "unexpected new unassigned row");
            } else {
                check(entry.getKey() > 0 && wanted != null && resource != null && wanted.contains(resource)
                    && addedPairs.add(new MppTaskOptions.Edge(task, resource)) && MppReadbackResources.safeNewAssignment(a),
                    "unexpected or invalid new assignment");
                Task previous = tasks.before.get(task);
                check(previous == null || previous.getResourceAssignments().stream()
                    .noneMatch(old -> Objects.equals(resource, old.getResourceUniqueID())), "assignment duplicated");
                affected.add(resource);
            }
        }
        return affected;
    }

    private static boolean defaultUnassigned(ResourceAssignment a, ProjectProperties p) {
        // Several MPP versions use a resource-less assignment to store task work.
        return unassigned(a) && defaultContour(a.getWorkContour()) && a.getCostRateTableIndex() == 0
            && (a.getUnits() == null || number(a.getUnits()).equals(100.0)) && number(a.getCost()).equals(0.0)
            && NO_DURATION.equals(amount(a.getDelay(), p)) && notes(a.getNotes()).isEmpty()
            && fields(null, null, NO_DURATION, 0.0, NO_DURATION, 0.0).equals(assignmentBaseline(a, p));
    }

    private static List<Object> assignmentFields(ResourceAssignment a, ProjectProperties p) {
        return fields(a.getTaskUniqueID(), unassigned(a) ? null : a.getResourceUniqueID(),
            a.getUnits() == null && unassigned(a) ? 100.0 : number(a.getUnits()), contour(a.getWorkContour()),
            a.getCostRateTableIndex(), a.getVariableRateUnits(), amount(a.getDelay(), p), notes(a.getNotes()),
            number(a.getBudgetCost()), amount(a.getBudgetWork(), p), assignmentBaseline(a, p));
    }

    private static List<Object> assignmentBaseline(ResourceAssignment a, ProjectProperties p) {
        return fields(a.getBaselineStart(), a.getBaselineFinish(), amount(a.getBaselineWork(), p), number(a.getBaselineCost()),
            amount(a.getBaselineBudgetWork(), p), number(a.getBaselineBudgetCost()));
    }

    private static boolean unassigned(ResourceAssignment assignment) {
        if (assignment.getResourceUniqueID() == null) return true;
        if (assignment.getResourceUniqueID() != 0) return false;
        Resource resource = assignment.getResource();
        return resource == null || text(resource.getName()).isEmpty();
    }

    private static boolean defaultContour(WorkContour contour) {
        return contour == null || contour == WorkContour.FLAT;
    }

    private static List<Object> contour(WorkContour contour) {
        if (defaultContour(contour)) return List.of();
        double[] curve = contour.getCurveValues();
        return fields(text(contour.getName()), contour.isContourManual(),
            curve == null ? List.of() : Arrays.stream(curve).boxed().toList());
    }

    private static List<Object> assignmentActuals(ResourceAssignment a, ProjectProperties p) {
        return fields(a.getActualStart(), a.getActualFinish(), amount(a.getActualWork(), p), amount(a.getOvertimeWork(), p),
            amount(a.getRemainingWork(), p), amount(a.getActualOvertimeWork(), p), amount(a.getRemainingOvertimeWork(), p),
            number(a.getActualCost()), number(a.getPercentageWorkComplete()), number(a.getRemainingUnits()));
    }

    private static List<Object> resourceFields(Resource r, ProjectProperties p, boolean omitCalendar) {
        var availability = r.getAvailability().stream().map(a -> fields(a.getRange(), number(a.getUnits()))).toList();
        var rates = new ArrayList<>();
        for (int i = 0; i < CostRateTable.MAX_TABLES; i++) {
            var table = r.getCostRateTable(i);
            if (table == null || table.isEmpty() || table.size() == 1 && table.get(0) == CostRateTableEntry.DEFAULT_ENTRY) {
                rates.add(List.of());
                continue;
            }
            rates.add(table.stream().map(entry -> {
                var values = new ArrayList<>();
                for (int j = 0; j < CostRateTableEntry.MAX_RATES; j++) values.add(rate(entry.getRate(j)));
                return fields(entry.getRange(), number(entry.getCostPerUse()), values);
            }).toList());
        }
        return fields(text(r.getName()), r.getType(), r.getNull(), r.getGeneric(), r.getActive(), r.getBudget(),
            r.getParentResourceUniqueID(), omitCalendar ? null : r.getCalendarUniqueID(), text(r.getInitials()), text(r.getCode()),
            text(r.getEmailAddress()), text(r.getGroup()), text(r.getMaterialLabel()), notes(r.getNotes()),
            r.getAccrueAt(), r.getCanLevel(), r.getBookingType(), number(r.getMaxUnits()), number(r.getCostPerUse()),
            rate(r.getStandardRate()), rate(r.getOvertimeRate()), availability, rates,
            amount(r.getBaselineWork(), p), number(r.getBaselineCost()),
            amount(r.getBaselineBudgetWork(), p), number(r.getBaselineBudgetCost()));
    }

    private static List<Object> resourceTotals(Resource r, ProjectProperties p) {
        return fields(r.getStart(), r.getFinish(), amount(r.getWork(), p), amount(r.getActualWork(), p),
            amount(r.getRemainingWork(), p), amount(r.getOvertimeWork(), p), number(r.getActualCost()));
    }

    private static List<Object> calendarUnits(ProjectCalendar c) {
        return fields(c.getMinutesPerDay(), c.getMinutesPerWeek(), c.getMinutesPerMonth(), c.getMinutesPerYear(), c.getDaysPerMonth());
    }

    private static List<Object> calendar(ProjectCalendar c) {
        var exceptions = c.getCalendarExceptions().stream().map(e -> fields(text(e.getName()),
            e.getRecurring() == null ? e.getFromDate() : null, e.getRecurring() == null ? e.getToDate() : null,
            recurring(e.getRecurring()), hours(e))).toList();
        var workWeeks = c.getWorkWeeks().stream().map(w -> fields(text(w.getName()), w.getDateRange(), weekdays(w))).toList();
        return fields(text(c.getName()), c.getParentUniqueID(), c.getType(), c.getPersonal(), weekdays(c),
            c.getMinutesPerDay(), c.getMinutesPerWeek(), c.getMinutesPerMonth(), c.getMinutesPerYear(), c.getDaysPerMonth(),
            exceptions, workWeeks);
    }

    private static List<List<Object>> weekdays(ProjectCalendarDays days) {
        var result = new ArrayList<List<Object>>(7);
        for (DayOfWeek day : DayOfWeek.values()) {
            DayType type = days.getCalendarDayType(day);
            result.add(fields(type, type == DayType.NON_WORKING ? List.of() : hours(days.getCalendarHours(day))));
        }
        return result;
    }

    private static List<LocalTimeRange> hours(List<LocalTimeRange> ranges) {
        return ranges == null ? List.of() : ranges.stream().sorted().toList();
    }

    private static List<Object> recurring(RecurringData rule) {
        if (rule == null) return null;
        var days = new ArrayList<DayOfWeek>();
        for (DayOfWeek day : DayOfWeek.values()) if (rule.getWeeklyDay(day)) days.add(day);
        return fields(rule.getRecurrenceType(), rule.getStartDate(), rule.getUseEndDate(),
            rule.getUseEndDate() ? rule.getFinishDate() : rule.getOccurrences(), rule.getWorkingDaysOnly(),
            rule.getFrequency(), rule.getRelative(), rule.getDayOfWeek(), rule.getDayNumber(), rule.getMonthNumber(), days);
    }

    private static <T extends ProjectEntityWithUniqueID> Map<Integer, T> index(Iterable<T> items) throws IOException {
        Map<Integer, T> result = new HashMap<>();
        for (T item : items) {
            Integer uid = item.getUniqueID();
            check(uid != null && result.putIfAbsent(uid, item) == null, "missing or duplicate UID");
        }
        return result;
    }

    private static Map<Integer, List<Integer>> outline(ProjectFile project, Map<Integer, Task> tasks, Set<Integer> omit)
            throws IOException {
        Map<Integer, List<Integer>> result = new HashMap<>();
        Set<Integer> seen = new HashSet<>();
        result.put(null, children(project.getChildTasks(), tasks, seen, null, omit));
        for (var entry : tasks.entrySet()) {
            List<Integer> retained = children(entry.getValue().getChildTasks(), tasks, seen, entry.getKey(), omit);
            if (omit.contains(entry.getKey())) {
                check(retained.isEmpty(), "unexpected child of changed task");
            } else {
                result.put(entry.getKey(), retained);
            }
        }
        return result;
    }

    private static List<Integer> children(List<Task> children, Map<Integer, Task> tasks, Set<Integer> seen,
                                          Integer parent, Set<Integer> omit) throws IOException {
        List<Integer> result = new ArrayList<>(children.size());
        for (Task child : children) {
            Integer uid = child.getUniqueID();
            check(tasks.get(uid) == child && seen.add(uid) && Objects.equals(parent, child.getParentTaskUniqueID()), "invalid task tree");
            if (!omit.contains(uid)) result.add(uid);
        }
        return result;
    }

    // The same elapsed and working minutes have different scheduling semantics, as do percentage lags.
    private record Span(TimeUnit unit, double value) { }
    private static final Span NO_DURATION = new Span(TimeUnit.MINUTES, 0.0);

    private static Span duration(Duration value, ProjectProperties props) {
        if (value == null) return null;
        if (value.getDuration() == 0.0) return NO_DURATION;
        TimeUnit unit = value.getUnits();
        if (unit == TimeUnit.PERCENT || unit == TimeUnit.ELAPSED_PERCENT) return new Span(unit, value.getDuration());
        TimeUnit minutes = unit.isElapsed() ? TimeUnit.ELAPSED_MINUTES : TimeUnit.MINUTES;
        double magnitude = value.convertUnits(minutes, props).getDuration();
        return new Span(minutes, Math.rint(magnitude * 1_000_000) / 1_000_000);
    }

    private static Span amount(Duration value, ProjectProperties props) {
        return value == null ? NO_DURATION : duration(value, props);
    }

    private static List<Object> rate(Rate value) {
        return value == null || value.getAmount() == 0.0 ? List.of() : fields(value.getAmount(), value.getUnits());
    }

    private static List<Object> fields(Object... values) { return Arrays.asList(values); }
    private static Double number(Number number) { return number == null || number.doubleValue() == 0.0 ? 0.0 : number.doubleValue(); }
    private static String text(String text) { return text == null ? "" : text; }
    private static String notes(String notes) { return text(notes).replace("\r\n", "\n").replace('\r', '\n'); }
    private static LocalDate day(LocalDateTime timestamp) { return timestamp == null ? null : timestamp.toLocalDate(); }

    private static void checkDates(Task task) throws IOException {
        check(task.getStart() != null && task.getFinish() != null && !task.getFinish().isBefore(task.getStart()), "task dates");
    }

    private static void same(Object expected, Object actual, String field) throws IOException {
        check(Objects.equals(expected, actual), field);
    }

    // Allow adjacent encodings only; cap the difference even for very large totals.
    private static boolean sameRoundoffMoney(Number a, Number b) {
        double x = number(a), y = number(b);
        return Double.compare(x, y) == 0 || x != 0.0 && y != 0.0 && Double.isFinite(x) && Double.isFinite(y)
            && Math.abs(x - y) < 0.0001 && Math.nextUp(Math.min(x, y)) == Math.max(x, y);
    }

    private enum Group { READ, PROJECT, TASK, DEPENDENCY, CALENDAR, RESOURCE, ASSIGNMENT }

    private static void check(boolean condition, String field) throws IOException {
        if (!condition) throw new Mismatch(null, field, null);
    }

    private static final class Mismatch extends IOException {
        private final Group group;

        private Mismatch(Group group, String field, Exception cause) {
            super(field, cause);
            this.group = group;
        }
    }

    private static final class LimitExceeded extends IOException { }
}
