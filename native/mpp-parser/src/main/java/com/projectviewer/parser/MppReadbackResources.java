package com.projectviewer.parser;

import java.io.IOException;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import org.mpxj.Duration;
import org.mpxj.ProjectFile;
import org.mpxj.Resource;
import org.mpxj.ResourceAssignment;
import org.mpxj.ResourceType;

/** Resolve only the resources explicitly selected in the task request against readback. */
final class MppReadbackResources {
    private MppReadbackResources() { }

    record Expected(Map<Integer, Set<Integer>> byTask, Set<Integer> addedUids) {
        boolean edits(int task) { return byTask.containsKey(task); }
    }

    static Expected resolve(ProjectFile before, ProjectFile after, Map<Integer, MppTaskOptions> edits) throws IOException {
        var requestedNames = new HashSet<String>();
        for (var options : edits.values()) {
            if (options.resources() == null) continue;
            for (var selected : options.resources()) if (selected.name() != null) requestedNames.add(selected.name());
        }
        var addedByName = new HashMap<String, Resource>();
        var addedUids = new HashSet<Integer>();
        for (var resource : after.getResources()) {
            Integer uid = resource.getUniqueID();
            check(uid != null, "resource UID");
            if (before.getResourceByUniqueID(uid) != null) continue;
            check(uid > 0 && requestedNames.contains(resource.getName()) && addedUids.add(uid)
                    && addedByName.putIfAbsent(resource.getName(), resource) == null, "unexpected new resource");
            check(resource.getType() == ResourceType.WORK && resource.getActive() && !resource.getNull()
                    && !resource.getGeneric() && !resource.getBudget() && resource.getParentResourceUniqueID() == null,
                    "new resource defaults");
        }
        check(requestedNames.equals(addedByName.keySet()), "missing requested resource");
        var byTask = new HashMap<Integer, Set<Integer>>();
        for (var entry : edits.entrySet()) {
            if (entry.getValue().resources() == null) continue;
            var selected = new HashSet<Integer>();
            for (var choice : entry.getValue().resources()) {
                var resource = choice.uid() == null ? addedByName.get(choice.name()) : before.getResourceByUniqueID(choice.uid());
                check(resource != null && selected.add(resource.getUniqueID()), "invalid resource selection");
            }
            byTask.put(entry.getKey(), Set.copyOf(selected));
        }
        return new Expected(Map.copyOf(byTask), Set.copyOf(addedUids));
    }

    static boolean removablePlaceholder(ResourceAssignment assignment) {
        Integer uid = assignment.getResourceUniqueID();
        Resource resource = assignment.getResource();
        boolean unassigned = uid == null || uid == 0 && (resource == null || Objects.toString(resource.getName(), "").isEmpty());
        return unassigned && !MppTaskOptions.hasHistory(assignment)
                && Objects.toString(assignment.getNotes(), "").isEmpty()
                && !nonzero(assignment.getBudgetWork()) && !nonzero(assignment.getBudgetCost());
    }

    static boolean safeNewAssignment(ResourceAssignment assignment) {
        return !MppTaskOptions.hasHistory(assignment)
                && assignment.getStart() != null && assignment.getFinish() != null
                && !assignment.getFinish().isBefore(assignment.getStart())
                && Objects.toString(assignment.getNotes(), "").isEmpty()
                && !nonzero(assignment.getBudgetWork()) && !nonzero(assignment.getBudgetCost());
    }

    private static boolean nonzero(Duration value) { return value != null && value.getDuration() != 0; }
    private static boolean nonzero(Number value) { return value != null && value.doubleValue() != 0; }

    private static void check(boolean condition, String category) throws IOException {
        if (!condition) throw new IOException(category);
    }
}
