package com.projectviewer.parser;

import java.awt.Color;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import org.apache.poi.poifs.filesystem.DirectoryEntry;
import org.apache.poi.poifs.filesystem.DocumentEntry;
import org.apache.poi.poifs.filesystem.DocumentInputStream;
import org.apache.poi.poifs.filesystem.POIFSFileSystem;
import org.mpxj.FieldType;
import org.mpxj.ProjectFile;
import org.mpxj.TaskField;
import org.mpxj.View;
import org.mpxj.ViewState;
import org.mpxj.ViewType;
import org.mpxj.common.ByteArrayHelper;
import org.mpxj.common.FieldTypeHelper;
import org.mpxj.mpp.BackgroundPattern;
import org.mpxj.mpp.GanttChartView;
import org.mpxj.mpp.SplitView9;
import org.mpxj.mpp.TableFontStyle;

/**
 * Extracts task row font and background colors from MPP views.
 *
 * <p>MPXJ parses {@code COLUMN_PROPERTIES} ({@link TableFontStyle}) only for {@link GanttChartView}
 * instances, ignoring {@link ViewType#TASK_SHEET} and {@link ViewType#TASK_USAGE} views. When the
 * active or fallback view is a non-Gantt task sheet in an MPP14 file, this reader extracts its
 * {@code COLUMN_PROPERTIES} directly from the OLE {@code CV_iew} storage using targeted seeks.
 */
final class MppViewStyleReader {
    private static final String MPP14_VIEW_DIR = "   214";
    private static final String VIEW_SUBDIR = "CV_iew";
    private static final int VARMETA12_MAGIC = 0xFADFADBA;
    private static final int VIEW_PROPERTIES_TYPE = 6;
    private static final int COLUMN_PROPERTIES_KEY = 574619660; // 0x2240000c
    private static final int MPP14_STYLE_RECORD_SIZE = 44;
    private static final int MAX_VIEW_PROPS_BYTES = 16 * 1024 * 1024;
    private static final int FLAG_COLOR_CHANGED = 0x08;
    private static final int FLAG_BG_COLOR_CHANGED = 0x40;
    private static final int FLAG_BG_PATTERN_CHANGED = 0x80;

    private MppViewStyleReader() { }

    record StyleKey(int viewId, int rowUid, int fieldId) { }

    static Map<Integer, MppParser.TaskStyle> extractTaskStyles(Path input, ProjectFile project) {
        if (project == null || project.getViews() == null) return Map.of();
        List<View> candidates = candidateViews(project);
        if (candidates.isEmpty()) return Map.of();

        for (View view : candidates) {
            Map<Integer, MppParser.TaskStyle> styles = extractViewStyles(input, project, view);
            if (!styles.isEmpty()) return styles;
        }
        return Map.of();
    }

    static Integer primaryStyleViewId(Path input, ProjectFile project) {
        if (project == null || project.getViews() == null) return null;
        List<View> candidates = candidateViews(project);
        if (candidates.isEmpty()) return null;

        Integer fallbackId = null;
        for (View view : candidates) {
            if (fallbackId == null && view.getID() != null) {
                fallbackId = view.getID();
            }
            if (!extractViewStyles(input, project, view).isEmpty() && view.getID() != null) {
                return view.getID();
            }
        }
        return fallbackId;
    }

    private static Map<Integer, MppParser.TaskStyle> extractViewStyles(
            Path input, ProjectFile project, View view) {
        if (view instanceof GanttChartView gantt) {
            return extractFromTableFontStyles(gantt.getTableFontStyles());
        }
        if (input != null && view.getID() != null && isMpp14(project)) {
            return readMpp14ViewStyles(input, project, view.getID());
        }
        return Map.of();
    }

    /**
     * Reads raw MPP14 background pattern values per (viewId, rowUid, normalizedFieldId) so the
     * writer can restore non-transparent patterns that Aspose.Tasks resets to Hollow on load.
     * Field ID {@code -1} (whole row) is normalized to {@code 0} ({@code Field.Undefined}).
     */
    static Map<StyleKey, Integer> readMpp14BackgroundPatterns(Path input) {
        if (input == null) return Map.of();
        try (POIFSFileSystem fs = new POIFSFileSystem(input.toFile(), true)) {
            DirectoryEntry root = fs.getRoot();
            if (!root.hasEntry(MPP14_VIEW_DIR)) return Map.of();
            DirectoryEntry viewRoot = (DirectoryEntry) root.getEntry(MPP14_VIEW_DIR);
            if (!viewRoot.hasEntry(VIEW_SUBDIR)) return Map.of();
            DirectoryEntry viewDir = (DirectoryEntry) viewRoot.getEntry(VIEW_SUBDIR);
            if (!viewDir.hasEntry("VarMeta") || !viewDir.hasEntry("Var2Data")) return Map.of();

            List<int[]> viewEntries = readVarMeta12Entries(viewDir, VIEW_PROPERTIES_TYPE);
            if (viewEntries.isEmpty()) return Map.of();

            Map<StyleKey, Integer> patterns = new HashMap<>();
            for (int[] entry : viewEntries) {
                int viewId = entry[0];
                int propsOffset = entry[1];
                byte[] propsBytes;
                try (InputStream varData = new DocumentInputStream((DocumentEntry) viewDir.getEntry("Var2Data"))) {
                    propsBytes = readVar2DataEntry(varData, propsOffset);
                }
                if (propsBytes == null) continue;
                byte[] columnProps = findProps9Entry(propsBytes, COLUMN_PROPERTIES_KEY);
                if (columnProps == null || columnProps.length < MPP14_STYLE_RECORD_SIZE) continue;
                int count = columnProps.length / MPP14_STYLE_RECORD_SIZE;
                for (int i = 0; i < count; i++) {
                    int offset = i * MPP14_STYLE_RECORD_SIZE;
                    int rowUid = ByteArrayHelper.getInt(columnProps, offset);
                    if (rowUid <= 0) continue;
                    int fieldId = ByteArrayHelper.getInt(columnProps, offset + 4);
                    int normalizedField = fieldId == -1 ? 0 : fieldId;
                    int pattern = ByteArrayHelper.getShort(columnProps, offset + 36);
                    int flags = ByteArrayHelper.getShort(columnProps, offset + 40);
                    StyleKey key = new StyleKey(viewId, rowUid, normalizedField);
                    if ((flags & FLAG_BG_PATTERN_CHANGED) != 0 && pattern == 0) {
                        patterns.put(key, 0);
                    } else if (pattern > 0) {
                        patterns.put(key, pattern);
                    }
                }
            }
            return patterns;
        } catch (Exception ignored) {
            return Map.of();
        }
    }

    private static List<int[]> readVarMeta12Entries(DirectoryEntry viewDir, int targetType) throws IOException {
        try (InputStream in = new DocumentInputStream((DocumentEntry) viewDir.getEntry("VarMeta"))) {
            byte[] header = readExact(in, 24);
            if (header == null) return List.of();
            int magic = ByteArrayHelper.getInt(header, 0);
            if (magic != 0 && magic != VARMETA12_MAGIC) return List.of();
            int itemCount = ByteArrayHelper.getInt(header, 8);
            if (itemCount <= 0 || itemCount > 100_000) return List.of();

            List<int[]> result = new ArrayList<>();
            byte[] entry = new byte[12];
            for (int i = 0; i < itemCount; i++) {
                if (!readFully(in, entry)) break;
                int id = ByteArrayHelper.getInt(entry, 0);
                int offset = ByteArrayHelper.getInt(entry, 4);
                int type = ByteArrayHelper.getShort(entry, 8);
                if (type == targetType && offset >= 0) {
                    result.add(new int[]{id, offset});
                }
            }
            return result;
        }
    }

    private static List<View> candidateViews(ProjectFile project) {
        List<View> allViews = new ArrayList<>();
        for (View view : project.getViews()) {
            if (view != null) allViews.add(view);
        }
        if (allViews.isEmpty()) return List.of();

        Set<View> ordered = new LinkedHashSet<>();
        ViewState state = project.getViews().getViewState();
        String activeName = state == null ? null : state.getViewName();

        if (activeName != null && !activeName.isEmpty()) {
            View active = findByName(allViews, activeName);
            if (active instanceof SplitView9 split) {
                addIfTaskView(ordered, findByName(allViews, split.getUpperViewName()));
                addIfTaskView(ordered, findByName(allViews, split.getLowerViewName()));
            } else {
                addIfTaskView(ordered, active);
            }
        }

        // Prefer the default Gantt chart view next.
        for (View view : allViews) {
            if (view instanceof GanttChartView gantt && isDefaultGanttName(gantt)) {
                ordered.add(gantt);
            }
        }
        for (View view : allViews) {
            if (view instanceof GanttChartView) ordered.add(view);
        }
        for (View view : allViews) {
            if (view.getType() == ViewType.TASK_SHEET) ordered.add(view);
        }
        for (View view : allViews) {
            if (view.getType() == ViewType.TASK_USAGE) ordered.add(view);
        }
        return new ArrayList<>(ordered);
    }

    private static View findByName(List<View> views, String name) {
        if (name == null || name.isEmpty()) return null;
        for (View view : views) {
            if (name.equals(view.getName())) return view;
        }
        return null;
    }

    private static void addIfTaskView(Set<View> ordered, View view) {
        if (view == null) return;
        if (view instanceof GanttChartView
                || view.getType() == ViewType.TASK_SHEET
                || view.getType() == ViewType.TASK_USAGE) {
            ordered.add(view);
        }
    }

    private static boolean isDefaultGanttName(GanttChartView gantt) {
        String name = gantt.getName();
        return Objects.equals(gantt.getID(), 1)
                || "Gantt Chart".equalsIgnoreCase(name)
                || "甘特图".equals(name)
                || "甘特图(G)".equals(name);
    }

    private static boolean isMpp14(ProjectFile project) {
        Integer fileType = project.getProjectProperties() == null
                ? null
                : project.getProjectProperties().getMppFileType();
        return Integer.valueOf(14).equals(fileType);
    }

    static Map<Integer, MppParser.TaskStyle> extractFromTableFontStyles(TableFontStyle[] styles) {
        if (styles == null || styles.length == 0) return Map.of();
        StyleAccumulator acc = new StyleAccumulator();
        for (TableFontStyle style : styles) {
            if (style == null) continue;
            acc.accept(
                    style.getRowUniqueID(),
                    style.getFieldType(),
                    style.getColorChanged(),
                    style.getColor(),
                    style.getBackgroundColorChanged(),
                    style.getBackgroundColor(),
                    style.getBackgroundPatternChanged(),
                    style.getBackgroundPattern());
        }
        return acc.build();
    }

    static Map<Integer, MppParser.TaskStyle> parseMpp14ColumnProperties(ProjectFile project, byte[] data) {
        if (data == null || data.length < MPP14_STYLE_RECORD_SIZE) return Map.of();
        StyleAccumulator acc = new StyleAccumulator();
        int count = data.length / MPP14_STYLE_RECORD_SIZE;
        for (int i = 0; i < count; i++) {
            int offset = i * MPP14_STYLE_RECORD_SIZE;
            int rowUid = ByteArrayHelper.getInt(data, offset);
            if (rowUid <= 0) continue;
            int fieldId = ByteArrayHelper.getInt(data, offset + 4);
            FieldType field = FieldTypeHelper.getInstance(project, fieldId);
            Color fg = readMppColor(data, offset + 12);
            Color bg = readMppColor(data, offset + 24);
            BackgroundPattern pattern = BackgroundPattern.getInstance(ByteArrayHelper.getShort(data, offset + 36));
            int flags = ByteArrayHelper.getShort(data, offset + 40);
            acc.accept(
                    rowUid,
                    field,
                    (flags & FLAG_COLOR_CHANGED) != 0,
                    fg,
                    (flags & FLAG_BG_COLOR_CHANGED) != 0,
                    bg,
                    (flags & FLAG_BG_PATTERN_CHANGED) != 0,
                    pattern);
        }
        return acc.build();
    }

    private static Map<Integer, MppParser.TaskStyle> readMpp14ViewStyles(
            Path input, ProjectFile project, int viewId) {
        try (POIFSFileSystem fs = new POIFSFileSystem(input.toFile(), true)) {
            DirectoryEntry root = fs.getRoot();
            if (!root.hasEntry(MPP14_VIEW_DIR)) return Map.of();
            DirectoryEntry viewRoot = (DirectoryEntry) root.getEntry(MPP14_VIEW_DIR);
            if (!viewRoot.hasEntry(VIEW_SUBDIR)) return Map.of();
            DirectoryEntry viewDir = (DirectoryEntry) viewRoot.getEntry(VIEW_SUBDIR);
            if (!viewDir.hasEntry("VarMeta") || !viewDir.hasEntry("Var2Data")) return Map.of();

            int propsOffset;
            try (InputStream varMeta = new DocumentInputStream((DocumentEntry) viewDir.getEntry("VarMeta"))) {
                propsOffset = findVarMeta12Offset(varMeta, viewId, VIEW_PROPERTIES_TYPE);
            }
            if (propsOffset < 0) return Map.of();

            byte[] propsBytes;
            try (InputStream varData = new DocumentInputStream((DocumentEntry) viewDir.getEntry("Var2Data"))) {
                propsBytes = readVar2DataEntry(varData, propsOffset);
            }
            if (propsBytes == null) return Map.of();

            byte[] columnProps = findProps9Entry(propsBytes, COLUMN_PROPERTIES_KEY);
            return parseMpp14ColumnProperties(project, columnProps);
        } catch (Exception ignored) {
            // Optional presentation styles must never break MPP parsing.
            return Map.of();
        }
    }

    private static int findVarMeta12Offset(InputStream in, int targetId, int targetType) throws IOException {
        byte[] header = readExact(in, 24);
        if (header == null) return -1;
        int magic = ByteArrayHelper.getInt(header, 0);
        if (magic != 0 && magic != VARMETA12_MAGIC) return -1;
        int itemCount = ByteArrayHelper.getInt(header, 8);
        if (itemCount <= 0 || itemCount > 100_000) return -1;

        byte[] entry = new byte[12];
        for (int i = 0; i < itemCount; i++) {
            if (!readFully(in, entry)) break;
            int id = ByteArrayHelper.getInt(entry, 0);
            int offset = ByteArrayHelper.getInt(entry, 4);
            int type = ByteArrayHelper.getShort(entry, 8);
            if (id == targetId && type == targetType) {
                return offset;
            }
        }
        return -1;
    }

    private static byte[] readVar2DataEntry(InputStream in, int offset) throws IOException {
        if (offset < 0) return null;
        if (!skipExact(in, offset)) return null;
        byte[] sizeBuf = readExact(in, 4);
        if (sizeBuf == null) return null;
        int size = ByteArrayHelper.getInt(sizeBuf, 0);
        if (size <= 0 || size > MAX_VIEW_PROPS_BYTES) return null;
        return readExact(in, size);
    }

    static byte[] findProps9Entry(byte[] propsBytes, int targetKey) {
        if (propsBytes == null || propsBytes.length < 16) return null;
        int itemCount = ByteArrayHelper.getShort(propsBytes, 12);
        int pos = 16;
        for (int i = 0; i < itemCount && pos + 12 <= propsBytes.length; i++) {
            int itemSize = ByteArrayHelper.getInt(propsBytes, pos);
            int itemKey = ByteArrayHelper.getInt(propsBytes, pos + 4);
            pos += 12;
            if (itemSize < 1 || pos + itemSize > propsBytes.length) break;
            if (itemKey == targetKey) {
                byte[] copy = new byte[itemSize];
                System.arraycopy(propsBytes, pos, copy, 0, itemSize);
                return copy;
            }
            pos += itemSize;
            if ((itemSize & 1) != 0 && pos < propsBytes.length) {
                pos++;
            }
        }
        return null;
    }

    private static Color readMppColor(byte[] data, int offset) {
        if (offset + 4 > data.length) return null;
        if ((data[offset + 3] & 0xFF) != 0) return null;
        return new Color(data[offset] & 0xFF, data[offset + 1] & 0xFF, data[offset + 2] & 0xFF);
    }

    private static byte[] readExact(InputStream in, int length) throws IOException {
        byte[] buf = new byte[length];
        return readFully(in, buf) ? buf : null;
    }

    private static boolean readFully(InputStream in, byte[] buf) throws IOException {
        int off = 0;
        while (off < buf.length) {
            int n = in.read(buf, off, buf.length - off);
            if (n < 0) return false;
            off += n;
        }
        return true;
    }

    private static boolean skipExact(InputStream in, long bytes) throws IOException {
        long remaining = bytes;
        while (remaining > 0) {
            long skipped = in.skip(remaining);
            if (skipped > 0) {
                remaining -= skipped;
            } else {
                if (in.read() < 0) return false;
                remaining--;
            }
        }
        return true;
    }

    private static final class StyleAccumulator {
        private final Map<Integer, String> rowFonts = new HashMap<>();
        private final Map<Integer, String> rowBgs = new HashMap<>();
        private final Map<Integer, String> nameFonts = new HashMap<>();
        private final Map<Integer, String> nameBgs = new HashMap<>();

        void accept(
                int rowUid,
                FieldType field,
                boolean colorChanged,
                Color color,
                boolean bgColorChanged,
                Color bgColor,
                boolean bgPatternChanged,
                BackgroundPattern bgPattern) {
            if (rowUid <= 0) return;
            boolean wholeRow = field == null;
            boolean nameCell = field == TaskField.NAME;
            if (!wholeRow && !nameCell) return;

            Map<Integer, String> fonts = wholeRow ? rowFonts : nameFonts;
            Map<Integer, String> bgs = wholeRow ? rowBgs : nameBgs;
            if (colorChanged) {
                if (color != null) fonts.put(rowUid, MppParser.hexColor(color));
                else fonts.remove(rowUid);
            }
            if (bgPatternChanged && bgPattern == BackgroundPattern.TRANSPARENT) {
                bgs.remove(rowUid);
            } else if (bgColorChanged) {
                if (bgColor != null && (!bgPatternChanged || bgPattern != BackgroundPattern.TRANSPARENT)) {
                    bgs.put(rowUid, MppParser.hexColor(bgColor));
                } else {
                    bgs.remove(rowUid);
                }
            }
        }

        Map<Integer, MppParser.TaskStyle> build() {
            Set<Integer> uids = new HashSet<>();
            uids.addAll(rowFonts.keySet());
            uids.addAll(rowBgs.keySet());
            uids.addAll(nameFonts.keySet());
            uids.addAll(nameBgs.keySet());
            if (uids.isEmpty()) return Map.of();
            Map<Integer, MppParser.TaskStyle> result = new HashMap<>();
            for (Integer uid : uids) {
                String font = rowFonts.containsKey(uid) ? rowFonts.get(uid) : nameFonts.get(uid);
                String bg = rowBgs.containsKey(uid) ? rowBgs.get(uid) : nameBgs.get(uid);
                if (font != null || bg != null) result.put(uid, new MppParser.TaskStyle(font, bg));
            }
            return result;
        }
    }
}
