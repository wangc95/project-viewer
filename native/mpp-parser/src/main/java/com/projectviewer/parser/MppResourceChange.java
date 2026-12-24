package com.projectviewer.parser;

import com.fasterxml.jackson.databind.JsonNode;
import java.io.IOException;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Validated resource-scoped mutation request shared by the writer and readback guard. */
record MppResourceChange(Operation operation, List<Integer> uids, String name, String type, String group,
                         Double maxUnits, Double standardRate, String rateUnit) {
    enum Operation { ADD, EDIT, DELETE }
    private static final Set<String> FIELDS = Set.of(
            "scope", "operation", "uids", "name", "type", "group", "maxUnits", "standardRate", "rateUnit");

    static MppResourceChange parse(JsonNode json) throws IOException {
        check(json != null && json.isObject(), "resource request");
        for (var fields = json.fieldNames(); fields.hasNext();) check(FIELDS.contains(fields.next()), "resource field");
        check("resource".equals(text(json, "scope")), "resource scope");
        Operation operation;
        try {
            operation = Operation.valueOf(text(json, "operation").toUpperCase());
        } catch (RuntimeException error) {
            throw invalid();
        }
        List<Integer> uids = integers(json.get("uids"));
        String name = text(json, "name");
        String type = text(json, "type");
        String group = text(json, "group");
        Double maxUnits = number(json, "maxUnits");
        Double standardRate = number(json, "standardRate");
        String rateUnit = text(json, "rateUnit");
        check(name == null || validText(name, 255), "resource name");
        check(type == null || resourceType(type) >= 0, "resource type");
        check(group == null || validText(group, 255), "resource group");
        check(maxUnits == null || maxUnits > 0 && maxUnits <= 10_000, "resource max units");
        check(standardRate == null || standardRate >= 0, "resource standard rate");
        check(rateUnit == null || rateFormat(rateUnit) >= 0, "resource rate unit");
        boolean values = name != null || type != null || group != null || maxUnits != null
                || standardRate != null || rateUnit != null;
        if (operation == Operation.ADD) {
            check(uids.isEmpty() && name != null, "resource add fields");
        } else if (operation == Operation.EDIT) {
            check(!uids.isEmpty() && values, "resource edit fields");
        } else {
            check(!uids.isEmpty() && !values, "resource delete fields");
        }
        return new MppResourceChange(operation, List.copyOf(uids), name, type, group, maxUnits, standardRate, rateUnit);
    }

    private static List<Integer> integers(JsonNode value) throws IOException {
        if (value == null) return List.of();
        check(value.isArray() && value.size() <= 4096, "resource UIDs");
        var result = new ArrayList<Integer>();
        var seen = new HashSet<Integer>();
        for (JsonNode item : value) {
            check(item.isIntegralNumber() && item.canConvertToInt(), "resource UID");
            int uid = item.intValue();
            check(uid > 0 && seen.add(uid), "resource UID");
            result.add(uid);
        }
        return result;
    }

    private static String text(JsonNode object, String key) throws IOException {
        JsonNode value = object.get(key);
        if (value == null) return null;
        check(value.isTextual() && value.textValue().indexOf('\0') < 0, "resource text");
        return value.textValue();
    }

    private static Double number(JsonNode object, String key) throws IOException {
        JsonNode value = object.get(key);
        if (value == null) return null;
        check(value.isNumber() && Double.isFinite(value.doubleValue()), "resource number");
        return value.doubleValue();
    }

    private static boolean validText(String value, int max) {
        return !value.isBlank() && value.length() <= max && value.codePoints().noneMatch(Character::isISOControl);
    }

    static int resourceType(String value) {
        return switch (value.strip().toLowerCase()) {
            case "work" -> 1;
            case "material" -> 0;
            case "cost" -> 2;
            default -> -1;
        };
    }

    /** Aspose uses RateFormatType, while the app's JSON uses compact units such as h. */
    static int rateFormat(String value) {
        return switch (value.strip().toLowerCase()) {
            case "m", "min", "minute", "minutes" -> 0;
            case "h", "hr", "hour", "hours" -> 1;
            case "d", "day", "days" -> 2;
            case "w", "week", "weeks" -> 3;
            case "mo", "month", "months" -> 4;
            case "y", "year", "years" -> 5;
            case "material" -> 6;
            default -> -1;
        };
    }

    static String normalizedType(String value) { return value == null ? null : value.strip().toLowerCase(); }
    static boolean hasValues(MppResourceChange change) {
        return change.name != null || change.type != null || change.group != null || change.maxUnits != null
                || change.standardRate != null || change.rateUnit != null;
    }
    private static IOException invalid() { return new IOException("invalid resource request"); }
    private static void check(boolean condition, String message) throws IOException { if (!condition) throw invalid(); }
}
