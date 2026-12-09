package com.projectviewer.parser;

import static com.projectviewer.parser.MppTaskWriter.Code.MPP_WRITE_PREDECESSORS;
import static com.projectviewer.parser.MppTaskWriter.Code.MPP_WRITE_RESOURCES;
import static com.projectviewer.parser.MppTaskWriter.Code.MPP_WRITE_RESOURCE_HISTORY;
import static com.projectviewer.parser.MppTaskWriter.fail;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import org.mpxj.ProjectFile;
import org.mpxj.RelationType;
import org.mpxj.TimeUnit;

/** The opt-in SDK is needed only when a native relationship is actually edited. */
final class MppNativeRelationships {
    private static final long FIRST_REAL_DATE = LocalDate.of(2, 1, 1).atStartOfDay().toInstant(ZoneOffset.UTC).toEpochMilli();
    private Assignments assignments;

    void apply(Object sdkProject, Object sdkTask, ProjectFile source, MppTaskOptions options) throws Exception {
        if (options.resources() != null) {
            try {
                if (assignments == null) assignments = new Assignments();
                assignments.apply(sdkProject, sdkTask, source, options.resources());
            } catch (MppTaskWriter.Failure failure) {
                throw failure;
            } catch (Exception error) {
                throw fail(MPP_WRITE_RESOURCES);
            }
        }
        if (options.predecessors() != null) {
            try {
                new Links().apply(sdkProject, sdkTask, source, options.predecessors());
            } catch (MppTaskWriter.Failure failure) {
                throw failure;
            } catch (Exception error) {
                throw fail(MPP_WRITE_PREDECESSORS);
            }
        }
    }

    // Match MPXJ's MPP14 lag decoding: signed tenths of a minute, or signed whole percent.
    // Convert only values indistinguishable from an integer tick at floating-point precision.
    static int lagTicks(double amount, TimeUnit unit, ProjectFile project) throws MppTaskWriter.Failure {
        var properties = project.getProjectProperties();
        if (unit == null || !Double.isFinite(amount)) throw fail(MPP_WRITE_PREDECESSORS);
        double scale = switch (unit) {
            case MINUTES, ELAPSED_MINUTES -> 10;
            case HOURS, ELAPSED_HOURS -> 600;
            case DAYS -> 10.0 * value(properties.getMinutesPerDay());
            case ELAPSED_DAYS -> 14_400;
            case WEEKS -> 10.0 * value(properties.getMinutesPerWeek());
            case ELAPSED_WEEKS -> 100_800;
            case MONTHS -> 10.0 * value(properties.getMinutesPerDay()) * value(properties.getDaysPerMonth());
            case ELAPSED_MONTHS -> 432_000;
            case PERCENT, ELAPSED_PERCENT -> 1;
            case YEARS, ELAPSED_YEARS -> throw fail(MPP_WRITE_PREDECESSORS);
        };
        double ticks = amount * scale;
        double nearest = Math.rint(ticks);
        // MPP uses -1 as the unavailable-duration sentinel, including for percentage lag.
        if (scale <= 0 || !Double.isFinite(ticks) || nearest < Integer.MIN_VALUE || nearest > Integer.MAX_VALUE
                || nearest == -1 || (nearest == 0 && amount != 0)
                || Math.abs(ticks - nearest) > 2 * Math.ulp(ticks)) throw fail(MPP_WRITE_PREDECESSORS);
        return (int) nearest;
    }

    private static int value(Integer number) { return number == null ? 0 : number; }

    private static final class Links {
        private final Class<?> project = type("Project"), task = type("Task"), link = type("TaskLink");
        private final Class<?> links = type("TaskLinkCollection"), tasks = type("TaskCollection");
        private final Class<?> linkType = type("TaskLinkType"), lagType = type("TimeUnitType");
        private final Method getLinks = project.getMethod("getTaskLinks"), root = project.getMethod("getRootTask");
        private final Method uid = task.getMethod("getUid"), children = task.getMethod("getChildren");
        private final Method taskByUid = tasks.getMethod("getByUid", int.class);
        private final Method from = link.getMethod("getPredTask"), to = link.getMethod("getSuccTask");
        private final Method crossProject = link.getMethod("isCrossProject");
        private final Method getType = link.getMethod("getLinkType"), setType = link.getMethod("setLinkType", int.class);
        private final Method getLag = link.getMethod("getLinkLag"), setLag = link.getMethod("setLinkLag", int.class);
        private final Method getFormat = link.getMethod("getLagFormat"), setFormat = link.getMethod("setLagFormat", byte.class);
        private final Method add = links.getMethod("add", task, task, int.class), remove = links.getMethod("remove", Object.class);

        Links() throws ReflectiveOperationException { }

        void apply(Object sdkProject, Object sdkTask, ProjectFile source, List<MppTaskOptions.Predecessor> wanted) throws Exception {
            int target = (int) invoke(uid, sdkTask);
            Object collection = invoke(getLinks, sdkProject);
            var incoming = incoming(collection, target);
            var requests = new LinkedHashMap<Integer, MppTaskOptions.Predecessor>();
            for (var choice : wanted) {
                var predecessor = source.getTaskByUniqueID(choice.uid());
                if (choice.uid() <= 0 || choice.uid() == target || predecessor == null || predecessor.getNull()
                        || requests.putIfAbsent(choice.uid(), choice) != null) throw fail(MPP_WRITE_PREDECESSORS);
                if (choice.lag() != null) lagTicks(choice.lag(), choice.lagUnit(), source);
            }
            for (var entry : incoming.entrySet()) {
                if (!requests.containsKey(entry.getKey()) && !(boolean) invoke(remove, collection, entry.getValue())) {
                    throw fail(MPP_WRITE_PREDECESSORS);
                }
            }
            var top = invoke(children, invoke(root, sdkProject));
            for (var request : requests.values()) {
                Object item = incoming.get(request.uid());
                boolean added = item == null;
                int type;
                if (added) {
                    Object pred = invoke(taskByUid, top, request.uid());
                    if (pred == null || (int) invoke(uid, pred) != request.uid()) throw fail(MPP_WRITE_PREDECESSORS);
                    type = nativeType(request.type() == null ? RelationType.FINISH_START : request.type());
                    item = invoke(add, collection, pred, sdkTask, type);
                } else {
                    type = (int) invoke(getType, item);
                }
                int raw = (int) invoke(getLag, item);
                byte format = (byte) invoke(getFormat, item);
                if (!added && request.type() != null) {
                    int desired = nativeType(request.type());
                    if (type != desired) invoke(setType, item, desired);
                    type = desired;
                }
                if (request.lag() != null) {
                    int desired = lagTicks(request.lag(), request.lagUnit(), source);
                    byte desiredFormat = nativeFormat(request.lagUnit());
                    if (format != desiredFormat) invoke(setFormat, item, desiredFormat);
                    if (raw != desired || format != desiredFormat) invoke(setLag, item, desired);
                    raw = desired;
                    format = desiredFormat;
                } else if (added && raw != 0) {
                    throw fail(MPP_WRITE_PREDECESSORS);
                }
                // Don't rebuild surviving links; their native identity and any stored notes belong to the original.
                if ((int) invoke(getLag, item) != raw || (byte) invoke(getFormat, item) != format
                        || (int) invoke(getType, item) != type) throw fail(MPP_WRITE_PREDECESSORS);
            }
            if (!incoming(collection, target).keySet().equals(requests.keySet())) throw fail(MPP_WRITE_PREDECESSORS);
        }

        private Map<Integer, Object> incoming(Object collection, int target) throws Exception {
            var result = new HashMap<Integer, Object>();
            for (Object item : (Iterable<?>) collection) {
                Object successor = invoke(to, item);
                if (successor == null || (int) invoke(uid, successor) != target) continue;
                Object pred = invoke(from, item);
                if (pred == null || (boolean) invoke(crossProject, item)
                        || result.putIfAbsent((int) invoke(uid, pred), item) != null) throw fail(MPP_WRITE_PREDECESSORS);
            }
            return result;
        }

        private int nativeType(RelationType type) throws ReflectiveOperationException {
            return linkType.getField(switch (type) {
                case FINISH_FINISH -> "FinishToFinish";
                case FINISH_START -> "FinishToStart";
                case START_FINISH -> "StartToFinish";
                case START_START -> "StartToStart";
            }).getInt(null);
        }

        private byte nativeFormat(TimeUnit unit) throws ReflectiveOperationException, MppTaskWriter.Failure {
            return lagType.getField(switch (unit) {
                case MINUTES -> "Minute";
                case ELAPSED_MINUTES -> "ElapsedMinute";
                case HOURS -> "Hour";
                case ELAPSED_HOURS -> "ElapsedHour";
                case DAYS -> "Day";
                case ELAPSED_DAYS -> "ElapsedDay";
                case WEEKS -> "Week";
                case ELAPSED_WEEKS -> "ElapsedWeek";
                case MONTHS -> "Month";
                case ELAPSED_MONTHS -> "ElapsedMonth";
                case PERCENT -> "Percent";
                case ELAPSED_PERCENT -> "ElapsedPercent";
                case YEARS, ELAPSED_YEARS -> throw fail(MPP_WRITE_PREDECESSORS);
            }).getByte(null);
        }
    }

    private static final class Assignments {
        private final Class<?> project = type("Project"), task = type("Task"), resource = type("Resource");
        private final Class<?> assignment = type("ResourceAssignment"), assignments = type("ResourceAssignmentCollection");
        private final Class<?> resources = type("ResourceCollection"), nullable = type("NullableBool");
        private final Method getResources = project.getMethod("getResources");
        private final Method getCalendar = project.getMethod("getCalendar");
        private final Method setCalendar = resource.getMethod("setCalendar", type("Calendar"));
        private final Method getAssignments = project.getMethod("getResourceAssignments");
        private final Method resourceUid = resource.getMethod("getUid"), resourceName = resource.getMethod("getName");
        private final Method resourceByUid = resources.getMethod("getByUid", int.class);
        private final Method addResource = resources.getMethod("add", String.class);
        private final Method taskUid = task.getMethod("getUid"), taskAssignments = task.getMethod("getAssignments");
        private final Method taskStart = task.getMethod("getStart"), taskFinish = task.getMethod("getFinish");
        private final Method manualStart = task.getMethod("getManualStart"), manualFinish = task.getMethod("getManualFinish");
        private final Method isManual = task.getMethod("isManual"), asBoolean = nullable.getMethod("to_Boolean", nullable);
        private final Method assignmentUid = assignment.getMethod("getUid"), assignmentTask = assignment.getMethod("getTask");
        private final Method assignmentResource = assignment.getMethod("getResource");
        private final Method setResource = assignment.getMethod("setResource", resource);
        private final Method addAssignment = assignments.getMethod("add", task, resource);
        private final Method assignmentByUid = assignments.getMethod("getByUid", int.class);
        private final Method removeAssignment = assignments.getMethod("remove", Object.class);
        private final Method start = assignment.getMethod("getStart"), setStart = assignment.getMethod("setStart", Date.class);
        private final Method finish = assignment.getMethod("getFinish"), setFinish = assignment.getMethod("setFinish", Date.class);
        private final Method resume = assignment.getMethod("getResume"), setResume = assignment.getMethod("setResume", Date.class);
        private final Method stop = assignment.getMethod("getStop"), setStop = assignment.getMethod("setStop", Date.class);

        Assignments() throws ReflectiveOperationException { }

        void apply(Object sdkProject, Object sdkTask, ProjectFile source, List<MppTaskOptions.ResourceChoice> wanted) throws Exception {
            int uid = (int) invoke(taskUid, sdkTask);
            var original = source.getTaskByUniqueID(uid);
            var assigned = new HashSet<Integer>();
            var collection = invoke(getAssignments, sdkProject);
            var current = new LinkedHashMap<Integer, Integer>();
            var placeholders = new ArrayList<Object>();
            for (Object item : (Iterable<?>) invoke(taskAssignments, sdkTask)) {
                int id = resourceId(item);
                if (id > 0) {
                    int aUid = (int) invoke(assignmentUid, item);
                    if (current.putIfAbsent(aUid, id) != null) throw fail(MPP_WRITE_RESOURCES);
                    assigned.add(id);
                } else {
                    placeholders.add(item);
                }
            }

            var wantedUids = new HashSet<Integer>();
            var additions = new ArrayList<Object>();
            if (!wanted.isEmpty()) {
                var resourceCollection = invoke(getResources, sdkProject);
                Map<String, Object> byName = new HashMap<>();
                if (wanted.stream().anyMatch(choice -> choice.name() != null)) {
                    for (Object item : (Iterable<?>) resourceCollection) {
                        String name = (String) invoke(resourceName, item);
                        if (name != null) byName.putIfAbsent(MppTaskOptions.nameKey(name), item);
                    }
                }
                for (var choice : wanted) {
                    Object item;
                    if (choice.uid() != null) {
                        var expected = source.getResourceByUniqueID(choice.uid());
                        item = invoke(resourceByUid, resourceCollection, choice.uid());
                        if (choice.uid() <= 0 || expected == null || expected.getNull() || item == null
                                || (int) invoke(resourceUid, item) != choice.uid()) throw fail(MPP_WRITE_RESOURCES);
                    } else {
                        String key = MppTaskOptions.nameKey(choice.name());
                        item = byName.get(key);
                        if (item == null) {
                            item = invoke(addResource, resourceCollection, choice.name());
                            // The MPP writer serializes a personal calendar that inherits this base calendar.
                            invoke(setCalendar, item, invoke(getCalendar, sdkProject));
                            byName.put(key, item);
                        }
                        // Exact names can be shared by two new tasks in this transaction, never by aliasing a source row.
                        if (source.getResourceByUniqueID((int) invoke(resourceUid, item)) != null
                                || !choice.name().equals(invoke(resourceName, item))) throw fail(MPP_WRITE_RESOURCES);
                    }
                    int resourceId = (int) invoke(resourceUid, item);
                    if (resourceId <= 0 || !wantedUids.add(resourceId)) throw fail(MPP_WRITE_RESOURCES);
                    if (!assigned.contains(resourceId)) additions.add(item);
                }
            }

            if (original != null) {
                for (var old : original.getResourceAssignments()) {
                    int id = value(old.getResourceUniqueID());
                    if (id > 0 && !wantedUids.contains(id) && MppTaskOptions.hasHistory(old)) {
                        throw fail(MPP_WRITE_RESOURCE_HISTORY);
                    }
                }
            }
            if (!additions.isEmpty()) {
                // add(task, null) reuses the existing unassigned row. Remove only a disposable
                // placeholder; the guard checks rows the SDK represented differently or did not load.
                if (placeholders.size() > 1) throw fail(MPP_WRITE_RESOURCES);
                for (Object placeholder : placeholders) {
                    int aUid = (int) invoke(assignmentUid, placeholder);
                    var old = source.getResourceAssignments().getByUniqueID(aUid);
                    if (old != null && (!Objects.equals(old.getTaskUniqueID(), uid)
                            || !MppReadbackResources.removablePlaceholder(old))) throw fail(MPP_WRITE_RESOURCE_HISTORY);
                    remove(collection, placeholder, aUid);
                }
                var effective = effectiveDates(sdkTask, original);
                for (Object item : additions) {
                    // Supplying a Resource to add() runs local effort-driven redistribution even in None.
                    // Associate the resource after creating a neutral, zero-work assignment instead.
                    var added = invoke(addAssignment, collection, sdkTask, null);
                    int aUid = (int) invoke(assignmentUid, added);
                    if (aUid <= 0 || source.getResourceAssignments().getByUniqueID(aUid) != null
                            || invoke(assignmentByUid, collection, aUid) != added
                            || (int) invoke(taskUid, invoke(assignmentTask, added)) != uid
                            || resourceId(added) != 0) throw fail(MPP_WRITE_RESOURCES);
                    invoke(setResource, added, item);
                    if ((int) invoke(resourceUid, item) != resourceId(added)) throw fail(MPP_WRITE_RESOURCES);
                    initializeDates(added, effective);
                }
            }
            for (var entry : current.entrySet()) {
                if (wantedUids.contains(entry.getValue())) continue;
                Object obsolete = invoke(assignmentByUid, collection, entry.getKey());
                if (obsolete == null || resourceId(obsolete) != entry.getValue()) throw fail(MPP_WRITE_RESOURCES);
                remove(collection, obsolete, entry.getKey());
            }
            var result = new HashSet<Integer>();
            for (Object item : (Iterable<?>) invoke(taskAssignments, sdkTask)) {
                int id = resourceId(item);
                if (id > 0) result.add(id);
            }
            if (!result.equals(wantedUids)) throw fail(MPP_WRITE_RESOURCES);
        }

        private void remove(Object collection, Object assignment, int uid) throws Exception {
            // ResourceAssignment.delete() rebalances retained work and rewrites task durations.
            if (!(boolean) invoke(removeAssignment, collection, assignment)
                    || invoke(assignmentByUid, collection, uid) != null) throw fail(MPP_WRITE_RESOURCES);
        }

        private int resourceId(Object item) throws Exception {
            Object owner = invoke(assignmentResource, item);
            return owner == null ? 0 : (int) invoke(resourceUid, owner);
        }

        private Dates effectiveDates(Object sdkTask, org.mpxj.Task original) throws Exception {
            boolean manual = (boolean) invoke(asBoolean, null, invoke(isManual, sdkTask));
            Date a = (Date) invoke(manual ? manualStart : taskStart, sdkTask);
            Date b = (Date) invoke(manual ? manualFinish : taskFinish, sdkTask);
            return new Dates(validDate(a) ? a : asDate(original == null ? null : original.getStart()),
                    validDate(b) ? b : asDate(original == null ? null : original.getFinish()));
        }

        private void initializeDates(Object item, Dates effective) throws Exception {
            Date a = (Date) invoke(start, item), b = (Date) invoke(finish, item);
            // Keep the dates and timephased work assigned by the SDK calendar when available.
            if (!validDate(a) && validDate(effective.start())) {
                invoke(setStart, item, effective.start());
                a = (Date) invoke(start, item);
            }
            if (!validDate(b) && validDate(effective.finish())) {
                invoke(setFinish, item, effective.finish());
                b = (Date) invoke(finish, item);
            }
            if (!validDate(a) || !validDate(b) || b.before(a)) throw fail(MPP_WRITE_RESOURCES);
            if (!validDate((Date) invoke(resume, item))) invoke(setResume, item, a);
            if (!validDate((Date) invoke(stop, item))) invoke(setStop, item, a);
        }
    }

    private record Dates(Date start, Date finish) { }

    private static boolean validDate(Date date) { return date != null && date.getTime() >= FIRST_REAL_DATE; }
    private static Date asDate(LocalDateTime timestamp) {
        return timestamp == null ? null : Date.from(timestamp.toInstant(ZoneOffset.UTC));
    }

    private static Class<?> type(String name) throws ClassNotFoundException {
        return Class.forName("com.aspose.tasks." + name);
    }

    private static Object invoke(Method method, Object target, Object... values) throws Exception {
        try {
            return method.invoke(target, values);
        } catch (InvocationTargetException error) {
            if (error.getCause() instanceof Error severe) throw severe;
            if (error.getCause() instanceof Exception cause) throw cause;
            throw error;
        }
    }
}
