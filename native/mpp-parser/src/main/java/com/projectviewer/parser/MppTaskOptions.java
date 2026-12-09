package com.projectviewer.parser;

import com.fasterxml.jackson.databind.JsonNode;
import java.io.IOException;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import org.mpxj.Duration;
import org.mpxj.ProjectFile;
import org.mpxj.RelationType;
import org.mpxj.ResourceAssignment;
import org.mpxj.Task;
import org.mpxj.TimeUnit;

/** Explicit outline and relationship choices shared by the writer and independent readback. */
record MppTaskOptions(Kind kind, Integer parentUid, List<ResourceChoice> resources,
                      List<Predecessor> predecessors, Integer childUid, JsonNode child) {
    static final Set<String> FIELDS = Set.of("kind", "parentUid", "resources", "predecessors", "childUid", "child");
    private static final int MAX_CHOICES = 4096;
    private static final int NEW_TASK = -1;
    private static final int NEW_CHILD = -2;

    enum Kind { ORDINARY, SUMMARY }
    record ResourceChoice(Integer uid, String name) { }
    record Predecessor(int uid, RelationType type, Double lag, TimeUnit lagUnit) { }

    static MppTaskOptions parse(JsonNode node, boolean add, boolean edit) throws IOException {
        var kindText = node.get("kind");
        var kind = kindText == null ? null : switch (text(kindText)) {
            case "ordinary" -> Kind.ORDINARY;
            case "summary" -> Kind.SUMMARY;
            default -> throw invalid();
        };
        var parent = integer(node.get("parentUid"), 0);
        var resources = readResources(node.get("resources"));
        var predecessors = readPredecessors(node.get("predecessors"));
        var childUid = integer(node.get("childUid"), 1);
        var child = node.get("child");
        if (kind == Kind.SUMMARY) {
            if (!add || (parent != null && parent != 0) || ((childUid == null) == (child == null))
                    || (child != null && (!child.isObject() || !"add".equals(child.path("operation").asText())
                        || child.has("child") || child.has("childUid") || child.has("parentUid")
                        || (child.has("kind") && !"ordinary".equals(child.path("kind").asText()))))) throw invalid();
        } else if (childUid != null || child != null) throw invalid();
        var result = new MppTaskOptions(kind, parent, resources, predecessors, childUid, child);
        if ((!add && kind != null) || (!add && !edit && result.hasChanges())) throw invalid();
        return result;
    }

    boolean isSummary() { return kind == Kind.SUMMARY; }

    boolean hasChanges() {
        return kind != null || parentUid != null || resources != null || predecessors != null || childUid != null || child != null;
    }

    boolean hasRelationships() { return resources != null || predecessors != null; }

    private static List<ResourceChoice> readResources(JsonNode value) throws IOException {
        if (value == null) return null;
        checkList(value);
        var result = new ArrayList<ResourceChoice>();
        var ids = new HashSet<Integer>();
        var names = new HashSet<String>();
        for (JsonNode item : value) {
            checkObject(item, Set.of("uid", "name"));
            Integer uid = integer(item.get("uid"), 1);
            String name = item.has("name") ? text(item.get("name")).strip() : null;
            if ((uid == null) == (name == null)) throw invalid();
            if (uid != null ? !ids.add(uid) : name.isEmpty() || name.length() > 255
                    || name.codePoints().anyMatch(Character::isISOControl) || !names.add(nameKey(name))) throw invalid();
            result.add(new ResourceChoice(uid, name));
        }
        return List.copyOf(result);
    }

    private static List<Predecessor> readPredecessors(JsonNode value) throws IOException {
        if (value == null) return null;
        checkList(value);
        var result = new ArrayList<Predecessor>();
        var seen = new HashSet<Integer>();
        for (JsonNode item : value) {
            checkObject(item, Set.of("uid", "type", "lag", "lagUnit"));
            Integer uid = integer(item.get("uid"), 1);
            if (uid == null || !seen.add(uid)) throw invalid();
            try {
                RelationType type = item.has("type") ? RelationType.valueOf(text(item.get("type"))) : null;
                JsonNode lag = item.get("lag");
                TimeUnit unit = item.has("lagUnit") ? TimeUnit.valueOf(text(item.get("lagUnit"))) : null;
                if ((lag == null) != (unit == null) || (lag != null && (!lag.isNumber() || !Double.isFinite(lag.doubleValue())
                        || unit == TimeUnit.YEARS || unit == TimeUnit.ELAPSED_YEARS))) throw invalid();
                result.add(new Predecessor(uid, type, lag == null ? null : lag.doubleValue(), unit));
            } catch (IllegalArgumentException error) {
                throw invalid();
            }
        }
        return List.copyOf(result);
    }

    private static void checkObject(JsonNode item, Set<String> allowed) throws IOException {
        if (!item.isObject()) throw invalid();
        for (var fields = item.fieldNames(); fields.hasNext();) if (!allowed.contains(fields.next())) throw invalid();
    }

    private static void checkList(JsonNode item) throws IOException {
        if (!item.isArray() || item.size() > MAX_CHOICES) throw invalid();
    }

    private static String text(JsonNode value) throws IOException {
        if (!value.isTextual()) throw invalid();
        return value.textValue();
    }

    private static Integer integer(JsonNode value, int minimum) throws IOException {
        if (value == null) return null;
        if (!value.isIntegralNumber() || !value.canConvertToInt() || value.intValue() < minimum) throw invalid();
        return value.intValue();
    }

    private static IOException invalid() { return new IOException("invalid task options"); }

    static int parentUid(Task task) {
        return task.getParentTaskUniqueID() == null ? 0 : task.getParentTaskUniqueID();
    }

    static String nameKey(String name) { return name.strip().toLowerCase(Locale.ROOT); }

    static void validate(ProjectFile source, Task task, MppTaskOptions change, MppTaskOptions child) throws MppTaskWriter.Failure {
        int target = task == null ? NEW_TASK : task.getUniqueID();
        int parent = change.parentUid == null ? (task == null ? 0 : parentUid(task)) : change.parentUid;
        if (change.parentUid != null && (parent == target || (parent != 0 && !isSummary(source.getTaskByUniqueID(parent)))
                || (task != null && isSummary(task)))) throw MppTaskWriter.fail(MppTaskWriter.Code.MPP_WRITE_PARENT);
        var newNames = new HashMap<String, String>();
        validateResources(source, task, change, newNames);
        if (child != null) validateResources(source, null, child, newNames);
        if (change.childUid != null) {
            Task first = source.getTaskByUniqueID(change.childUid);
            if (first == null || first.getNull() || isSummary(first) || first.getStart() == null || first.getFinish() == null
                    || first.getFinish().isBefore(first.getStart())) throw MppTaskWriter.fail(MppTaskWriter.Code.MPP_WRITE_PARENT);
        }
        boolean topologyChanged = change.isSummary() || (change.parentUid != null && task != null && parent != parentUid(task));
        if (!topologyChanged && change.predecessors == null && (child == null || child.predecessors == null)) return;
        var parents = new HashMap<Integer, Integer>();
        for (Task original : source.getTasks()) {
            Integer uid = original.getUniqueID();
            if (uid != null && uid > 0 && !original.getNull()) parents.put(uid, parentUid(original));
        }
        parents.put(target, parent);
        if (change.childUid != null) parents.put(change.childUid, target);
        if (child != null) parents.put(NEW_CHILD, target);
        var links = new ArrayList<Edge>();
        for (var relation : source.getRelations()) {
            var from = relation.getPredecessorTask();
            var to = relation.getSuccessorTask();
            if (from == null || to == null || !parents.containsKey(from.getUniqueID()) || !parents.containsKey(to.getUniqueID())) {
                throw MppTaskWriter.fail(MppTaskWriter.Code.MPP_WRITE_PREDECESSORS);
            }
            if (change.predecessors == null || to.getUniqueID() != target) links.add(new Edge(from.getUniqueID(), to.getUniqueID()));
        }
        addEdges(parents, links, target, change.predecessors);
        if (child != null) addEdges(parents, links, NEW_CHILD, child.predecessors);
        if (!hasAcyclicOutline(parents, links)) throw MppTaskWriter.fail(MppTaskWriter.Code.MPP_WRITE_CYCLE);
    }

    private static void addEdges(Map<Integer, Integer> parents, List<Edge> links, int to, List<Predecessor> predecessors)
            throws MppTaskWriter.Failure {
        if (predecessors == null) return;
        for (var predecessor : predecessors) {
            if (!parents.containsKey(predecessor.uid)) throw MppTaskWriter.fail(MppTaskWriter.Code.MPP_WRITE_PREDECESSORS);
            links.add(new Edge(predecessor.uid, to));
        }
    }

    private static boolean isSummary(Task task) {
        return task != null && !task.getNull() && (task.getSummary() || task.hasChildTasks());
    }

    private static void validateResources(ProjectFile source, Task task, MppTaskOptions change, Map<String, String> newNames)
            throws MppTaskWriter.Failure {
        if (change.resources == null) return;
        var keep = new HashSet<Integer>();
        var names = new HashSet<String>();
        for (var resource : source.getResources()) {
            if (resource.getName() != null && !resource.getNull()) names.add(nameKey(resource.getName()));
        }
        for (var choice : change.resources) {
            if (choice.uid != null) {
                var resource = source.getResourceByUniqueID(choice.uid);
                if (resource == null || resource.getNull()) throw MppTaskWriter.fail(MppTaskWriter.Code.MPP_WRITE_RESOURCES);
                keep.add(choice.uid);
            } else {
                String key = nameKey(choice.name), existing = newNames.putIfAbsent(key, choice.name);
                if (names.contains(key) || (existing != null && !existing.equals(choice.name))) {
                    throw MppTaskWriter.fail(MppTaskWriter.Code.MPP_WRITE_RESOURCES);
                }
            }
        }
        if (task != null) for (var assignment : task.getResourceAssignments()) {
            Integer resource = assignment.getResourceUniqueID();
            if (resource != null && resource > 0 && !keep.contains(resource) && hasHistory(assignment)) {
                throw MppTaskWriter.fail(MppTaskWriter.Code.MPP_WRITE_RESOURCE_HISTORY);
            }
        }
    }

    static boolean hasHistory(ResourceAssignment a) {
        if (a.getActualStart() != null || a.getActualFinish() != null || nonzero(a.getActualWork())
                || nonzero(a.getActualOvertimeWork()) || nonzero(a.getActualCost()) || nonzero(a.getActualOvertimeCost())
                || nonzero(a.getActualMaterial()) || !a.getRawTimephasedActualRegularWork().isEmpty()
                || !a.getRawTimephasedActualOvertimeWork().isEmpty() || !a.getRawTimephasedActualCost().isEmpty()
                || a.getBaselineStart() != null || a.getBaselineFinish() != null || nonzero(a.getBaselineWork())
                || nonzero(a.getBaselineCost()) || nonzero(a.getBaselineBudgetWork()) || nonzero(a.getBaselineBudgetCost())
                || !a.getRawTimephasedBaselineWork(0).isEmpty() || !a.getRawTimephasedBaselineCost(0).isEmpty()
                || !a.getRawTimephasedBaselineBudgetWork(0).isEmpty() || !a.getRawTimephasedBaselineBudgetCost(0).isEmpty()) return true;
        for (int i = 1; i <= 10; i++) {
            if (a.getBaselineStart(i) != null || a.getBaselineFinish(i) != null || nonzero(a.getBaselineWork(i))
                    || nonzero(a.getBaselineCost(i)) || nonzero(a.getBaselineBudgetWork(i)) || nonzero(a.getBaselineBudgetCost(i))
                    || !a.getRawTimephasedBaselineWork(i).isEmpty() || !a.getRawTimephasedBaselineCost(i).isEmpty()
                    || !a.getRawTimephasedBaselineBudgetWork(i).isEmpty() || !a.getRawTimephasedBaselineBudgetCost(i).isEmpty()) return true;
        }
        return false;
    }

    private static boolean nonzero(Number value) { return value != null && value.doubleValue() != 0; }
    private static boolean nonzero(Duration value) { return value != null && value.getDuration() != 0; }

    record Edge(int from, int to) { }

    // An incoming edge to a summary constrains its children; an outgoing edge depends on
    // its children. Split those vertices to check the effective graph without expanding edges.
    static boolean hasAcyclicOutline(Map<Integer, Integer> parents, List<Edge> links) {
        var vertices = new HashMap<Integer, Integer>();
        for (int uid : parents.keySet()) vertices.put(uid, 2 * vertices.size());
        int count = 2 * vertices.size();
        var out = new ArrayList<List<Integer>>(count);
        for (int i = 0; i < count; i++) out.add(new ArrayList<>());
        int[] incoming = new int[count];
        for (var entry : parents.entrySet()) {
            int in = vertices.get(entry.getKey());
            edge(out, incoming, in, in + 1);
            if (entry.getValue() == 0) continue;
            Integer parent = vertices.get(entry.getValue());
            if (parent == null) return false;
            edge(out, incoming, parent, in);
            edge(out, incoming, in + 1, parent + 1);
        }
        for (var link : links) {
            Integer from = vertices.get(link.from), to = vertices.get(link.to);
            if (from == null || to == null) return false;
            edge(out, incoming, from + 1, to);
        }
        var pending = new ArrayDeque<Integer>();
        for (int i = 0; i < count; i++) if (incoming[i] == 0) pending.add(i);
        int visited = 0;
        while (!pending.isEmpty()) {
            visited++;
            for (int next : out.get(pending.removeFirst())) if (--incoming[next] == 0) pending.add(next);
        }
        return visited == count;
    }

    private static void edge(List<List<Integer>> out, int[] incoming, int from, int to) {
        out.get(from).add(to);
        incoming[to]++;
    }
}
