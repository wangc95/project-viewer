package com.projectviewer.parser;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayDeque;
import java.util.Collections;
import java.util.Date;
import java.util.IdentityHashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import org.mpxj.ProjectFile;
import org.mpxj.TimeUnit;

/** Native outline edits and scoped rollups, without a compile-time dependency on Aspose. */
final class MppNativeOutline {
    // Aspose represents an unset date as year 1 rather than necessarily returning null.
    private static final long FIRST_REAL_DATE = LocalDateTime.of(2, 1, 1, 0, 0)
            .toInstant(ZoneOffset.UTC).toEpochMilli();

    private final int manualMode, noCalculation;
    private final byte minute, elapsedMinute, percent, elapsedPercent, estimatedPercent, estimatedElapsedPercent;
    private final Method getRoot, getMode, setMode, getProjectDuration;
    private final Method getChildren, byUid, addNew, addExisting, moveToSibling, getParent, getUid, getId, getLevel;
    private final Method isSummary, isManual, isNull, isActive, isDefined, toBoolean;
    private final Method getStart, getFinish, getManualStart, getManualFinish, setStart, setFinish;
    private final Method setManualStart, setManualFinish, setStartText, setFinishText;
    private final Method getDuration, getManualDuration, getProgress, setProgress, setDuration, setManualDuration;
    private final Method getDurationFormat, convertDuration, durationTimeSpan, durationUnit;

    MppNativeOutline() throws ReflectiveOperationException {
        Class<?> project = type("Project"), task = type("Task"), collection = type("TaskCollection");
        Class<?> duration = type("Duration"), mode = type("CalculationMode"), unit = type("TimeUnitType");
        Class<?> nullable = type("NullableBool");
        manualMode = mode.getField("Manual").getInt(null);
        noCalculation = mode.getField("None").getInt(null);
        minute = unit.getField("Minute").getByte(null);
        elapsedMinute = unit.getField("ElapsedMinute").getByte(null);
        percent = unit.getField("Percent").getByte(null);
        elapsedPercent = unit.getField("ElapsedPercent").getByte(null);
        estimatedPercent = unit.getField("PercentEstimated").getByte(null);
        estimatedElapsedPercent = unit.getField("ElapsedPercentEstimated").getByte(null);
        getRoot = project.getMethod("getRootTask");
        getMode = project.getMethod("getCalculationMode");
        setMode = project.getMethod("setCalculationMode", int.class);
        getProjectDuration = project.getMethod("getDuration", double.class, byte.class);
        getChildren = task.getMethod("getChildren");
        byUid = collection.getMethod("getByUid", int.class);
        addNew = collection.getMethod("add", String.class);
        addExisting = collection.getMethod("add", task);
        moveToSibling = task.getMethod("moveToSibling", task);
        getParent = task.getMethod("getParentTask");
        getUid = task.getMethod("getUid");
        getId = task.getMethod("getId");
        getLevel = task.getMethod("getOutlineLevel");
        isSummary = task.getMethod("isSummary");
        isManual = task.getMethod("isManual");
        isNull = task.getMethod("isNull");
        isActive = task.getMethod("isActive");
        isDefined = nullable.getMethod("isDefined");
        toBoolean = nullable.getMethod("to_Boolean", nullable);
        getStart = task.getMethod("getStart");
        getFinish = task.getMethod("getFinish");
        getManualStart = task.getMethod("getManualStart");
        getManualFinish = task.getMethod("getManualFinish");
        setStart = task.getMethod("setStart", Date.class);
        setFinish = task.getMethod("setFinish", Date.class);
        setStartText = task.getMethod("setStartText", String.class);
        setFinishText = task.getMethod("setFinishText", String.class);
        setManualStart = task.getMethod("setManualStart", Date.class);
        setManualFinish = task.getMethod("setManualFinish", Date.class);
        getDuration = task.getMethod("getDuration");
        getManualDuration = task.getMethod("getManualDuration");
        setDuration = task.getMethod("setDuration", duration);
        setManualDuration = task.getMethod("setManualDuration", duration);
        getProgress = task.getMethod("getPercentComplete");
        setProgress = task.getMethod("setPercentComplete", int.class);
        getDurationFormat = task.getMethod("getDurationFormat");
        convertDuration = duration.getMethod("convert", byte.class);
        durationTimeSpan = duration.getMethod("getTimeSpan");
        durationUnit = duration.getMethod("getTimeUnit");
    }

    /** Append to a validated summary (or the project root at UID 0). */
    Object addTask(Object sdkProject, int parentUid, String name) throws Exception {
        Object root = call(getRoot, sdkProject);
        Object parent = find(root, parentUid);
        List<?> siblings = children(parent);
        int size = siblings.size();
        int originalMode = enterMode(sdkProject, manualMode);
        try {
            Object task = call(addNew, siblings, name);
            checkPlacement(root, parent, task, (int) call(getUid, task), siblings, size);
            return task;
        } finally {
            restoreMode(sdkProject, originalMode, manualMode);
        }
    }

    /** Append a validated leaf without recreating it or reordering any of its peers. */
    Object moveTask(Object sdkProject, int uid, int parentUid) throws Exception {
        Object root = call(getRoot, sdkProject);
        Object task = find(root, uid), destination = find(root, parentUid);
        Object previous = call(getParent, task);
        if (uid <= 0 || task == destination || previous == null || (boolean) call(isSummary, task)
                || !children(task).isEmpty()) throw new IllegalArgumentException("Expected a native leaf");
        if (previous == destination) return task;
        List<?> oldSiblings = children(previous), newSiblings = children(destination);
        int oldSize = oldSiblings.size(), newSize = newSiblings.size();
        int originalMode = enterMode(sdkProject, manualMode);
        try {
            // moveToSibling is only safe within the same parent. add(Task) reparents
            // the same object, but may leave ID=0 and the old outline level on append.
            if (!(boolean) call(addExisting, newSiblings, task) || call(getParent, task) != destination) {
                throw new IllegalStateException("Native reparent failed");
            }
            // A null sibling means append and refreshes IDs/levels in Manual mode,
            // including when there is no other child. No placeholder task is needed.
            call(moveToSibling, task, (Object) null);
            checkPlacement(root, destination, task, uid, newSiblings, newSize);
            if (oldSiblings.size() != oldSize - 1 || oldSiblings.contains(task)
                    || previous != root && (boolean) call(isSummary, previous) != !oldSiblings.isEmpty()) {
                throw new IllegalStateException("Native source outline changed unexpectedly");
            }
            return task;
        } finally {
            restoreMode(sdkProject, originalMode, manualMode);
        }
    }

    private void checkPlacement(Object root, Object parent, Object task, int uid, List<?> siblings, int priorSize)
            throws Exception {
        if (uid <= 0 || (int) call(getUid, task) != uid || (int) call(getId, task) <= 0
                || call(byUid, children(root), uid) != task || call(getParent, task) != parent
                || (int) call(getLevel, task) != (int) call(getLevel, parent) + 1
                || siblings.size() != priorSize + 1 || siblings.get(priorSize) != task
                || parent != root && !(boolean) call(isSummary, parent)) {
            throw new IllegalStateException("Native task placement failed");
        }
    }

    /** Recompute the old/new parent chains from the final leaf data, not from the old outline. */
    void updateSummaries(Object sdkProject, ProjectFile source, int... parentUids) throws Exception {
        if (parentUids.length == 0) return;
        Object root = call(getRoot, sdkProject);
        Set<Object> affected = Collections.newSetFromMap(new IdentityHashMap<>());
        for (int uid : parentUids) {
            for (Object node = find(root, uid); node != null && affected.add(node); node = call(getParent, node)) {
                if (node == root) break;
            }
        }
        if (!affected.contains(root)) throw new IllegalStateException("Native root missing from parent chain");

        int originalMode = enterMode(sdkProject, noCalculation);
        try {
            // One bottom-up walk prevents rounded summary percentages or gaps inside
            // child summaries from counting as time worked, and avoids recursion.
            var stack = new ArrayDeque<RollupFrame>();
            stack.push(new RollupFrame(root, children(root)));
            while (!stack.isEmpty()) {
                RollupFrame frame = stack.peek();
                if (frame.children.hasNext()) {
                    Object child = frame.children.next();
                    stack.push(new RollupFrame(child, children(child)));
                } else {
                    stack.pop();
                    if (frame.task == root) {
                        // UID 0 is a separate row from the project's scheduling settings.
                        // Extend its interval if needed, but do not shrink it or rewrite totals.
                        writeSummary(sdkProject, source, frame.task, frame.rollup, true);
                    } else {
                        if (!frame.summary) {
                            // A former summary that lost its last child is now a leaf.
                            // Keep its last stored schedule and include it as a leaf above.
                            addLeaf(source, frame.task, frame.rollup);
                        } else if (affected.contains(frame.task)) {
                            writeSummary(sdkProject, source, frame.task, frame.rollup, false);
                        }
                        Object active = call(isActive, frame.task);
                        if (!flag(isNull, frame.task) && (active == null || !(boolean) call(isDefined, active)
                                || (boolean) call(toBoolean, null, active))) {
                            stack.peek().rollup.include(frame.rollup);
                        }
                    }
                }
            }
        } finally {
            restoreMode(sdkProject, originalMode, noCalculation);
        }
    }

    private void addLeaf(ProjectFile source, Object task, Rollup rollup) throws Exception {
        boolean manual = flag(isManual, task);
        Date start = date(manual ? getManualStart : getStart, task);
        Date finish = date(manual ? getManualFinish : getFinish, task);
        Object duration = call(manual ? getManualDuration : getDuration, task);
        double weight = duration != null && !percentUnit((byte) call(durationUnit, duration))
                ? (double) call(durationTimeSpan, duration) : 0;
        if (manual && (start == null || finish == null || weight == 0)) {
            // The SDK can expose textual manual fields as unset/zero even when MPXJ
            // can read an effective schedule. Do not replace present (possibly edited) values.
            var original = source.getTaskByUniqueID((int) call(getUid, task));
            if (original != null) {
                if (start == null) start = asDate(original.getStart());
                if (finish == null) finish = asDate(original.getFinish());
                var originalDuration = original.getDuration();
                if (weight == 0 && originalDuration != null && originalDuration.getUnits() != TimeUnit.PERCENT
                        && originalDuration.getUnits() != TimeUnit.ELAPSED_PERCENT) {
                    weight = originalDuration.convertUnits(originalDuration.getUnits().isElapsed()
                            ? TimeUnit.ELAPSED_MINUTES : TimeUnit.MINUTES, source.getProjectProperties())
                            .getDuration() * 60_000;
                }
            }
        }
        // A partially scheduled leaf contributes its known endpoint as a point.
        rollup.start = earlier(start, finish);
        rollup.finish = later(start, finish);
        int progress = (int) call(getProgress, task);
        // Like native summary progress, zero-duration milestones add no weight.
        if (Double.isFinite(weight) && weight > 0) {
            rollup.weight = weight;
            rollup.completed = weight * progress;
        }
    }

    private void writeSummary(Object sdkProject, ProjectFile source, Object task, Rollup rollup, boolean root)
            throws Exception {
        boolean manual = flag(isManual, task);
        Date oldStart = date(manual ? getManualStart : getStart, task);
        Date oldFinish = date(manual ? getManualFinish : getFinish, task);
        Date start = root ? earlier(oldStart, rollup.start) : rollup.start;
        Date finish = root ? later(oldFinish, rollup.finish) : rollup.finish;
        boolean differentStart = !Objects.equals(oldStart, start), differentFinish = !Objects.equals(oldFinish, finish);
        var original = source.getTaskByUniqueID((int) call(getUid, task));
        if (differentStart || differentFinish || !root && (original == null || !original.getSummary())) {
            var calendar = original == null ? source.getDefaultCalendar() : original.getEffectiveCalendar();
            double minutes = 0;
            byte unit = minute;
            if (start != null && finish != null) {
                if (calendar == null) {
                    minutes = (finish.getTime() - start.getTime()) / 60_000.0;
                    unit = elapsedMinute;
                } else {
                    minutes = calendar.getWork(LocalDateTime.ofInstant(start.toInstant(), ZoneOffset.UTC),
                            LocalDateTime.ofInstant(finish.toInstant(), ZoneOffset.UTC), TimeUnit.MINUTES).getDuration();
                }
            }
            if (!Double.isFinite(minutes) || minutes < 0 || minutes > Integer.MAX_VALUE / 10.0) {
                throw new IllegalStateException("Summary duration out of range");
            }
            Object duration = call(getProjectDuration, sdkProject, minutes, unit);
            byte format = (byte) call(getDurationFormat, task);
            if (unit == minute && !percentUnit(format)) duration = call(convertDuration, duration, format);
            call(manual ? setManualDuration : setDuration, task, duration);
            if (differentStart) {
                if (manual) call(setStartText, task, (Object) null);
                call(manual ? setManualStart : setStart, task, start);
            }
            if (differentFinish) {
                if (manual) call(setFinishText, task, (Object) null);
                call(manual ? setManualFinish : setFinish, task, finish);
            }
        }
        if (!root) {
            int progress = rollup.weight > 0 ? (int) Math.round(rollup.completed / rollup.weight) : 0;
            if (progress != (int) call(getProgress, task)) call(setProgress, task, progress);
        }
    }

    private static final class Rollup {
        Date start, finish;
        double weight, completed;

        void include(Rollup child) {
            start = earlier(start, child.start);
            finish = later(finish, child.finish);
            weight += child.weight;
            completed += child.completed;
        }
    }

    private static final class RollupFrame {
        final Object task;
        final Iterator<?> children;
        final boolean summary;
        final Rollup rollup = new Rollup();

        RollupFrame(Object task, List<?> children) {
            this.task = task;
            this.children = children.iterator();
            summary = !children.isEmpty();
        }
    }

    private boolean percentUnit(byte unit) {
        return unit == percent || unit == elapsedPercent || unit == estimatedPercent || unit == estimatedElapsedPercent;
    }

    private Object find(Object root, int uid) throws Exception {
        Object task = uid == 0 ? root : call(byUid, children(root), uid);
        if (uid < 0 || task == null || (int) call(getUid, task) != uid || flag(isNull, task)) {
            throw new IllegalArgumentException("Native task not found");
        }
        return task;
    }

    private List<?> children(Object task) throws Exception {
        return (List<?>) call(getChildren, task);
    }

    private Date date(Method getter, Object task) throws Exception {
        Date value = (Date) call(getter, task);
        return value == null || value.getTime() < FIRST_REAL_DATE ? null : value;
    }

    private boolean flag(Method getter, Object task) throws Exception {
        return (boolean) call(toBoolean, null, call(getter, task));
    }

    private static Date asDate(LocalDateTime value) {
        return value == null ? null : Date.from(value.toInstant(ZoneOffset.UTC));
    }

    private static Date earlier(Date a, Date b) {
        return a == null || b != null && b.before(a) ? b : a;
    }

    private static Date later(Date a, Date b) {
        return a == null || b != null && b.after(a) ? b : a;
    }

    private int enterMode(Object project, int mode) throws Exception {
        int previous = (int) call(getMode, project);
        if (previous != mode) call(setMode, project, mode);
        return previous;
    }

    private void restoreMode(Object project, int previous, int temporary) throws Exception {
        if (previous != temporary) call(setMode, project, previous);
    }

    private static Class<?> type(String name) throws ClassNotFoundException {
        return Class.forName("com.aspose.tasks." + name);
    }

    private static Object call(Method method, Object target, Object... arguments) throws Exception {
        try {
            return method.invoke(target, arguments);
        } catch (InvocationTargetException exception) {
            if (exception.getCause() instanceof Error error) throw error;
            if (exception.getCause() instanceof Exception cause) throw cause;
            throw exception;
        }
    }
}
