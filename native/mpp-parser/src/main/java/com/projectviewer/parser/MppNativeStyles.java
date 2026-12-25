package com.projectviewer.parser;

import static com.projectviewer.parser.MppTaskWriter.Code.MPP_WRITE_FAILED;
import static com.projectviewer.parser.MppTaskWriter.fail;

import java.awt.Color;
import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.UndeclaredThrowableException;
import java.nio.file.Path;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Pattern;

/** Native task row font and background color edits via Aspose.Tasks TableTextStyle. */
final class MppNativeStyles {
    private static final Pattern HEX_COLOR = Pattern.compile("^#[0-9A-Fa-f]{6}$");
    private static final Color TRANSPARENT = new Color(0, 0, 0, 0);

    private final Class<?> ganttChartView;
    private final int fieldUndefined, fieldTaskName, solidFill, hollow;
    private final Constructor<?> newTableTextStyle;
    private final Method getDefaultView, getViews, getViewUid, getTableTextStyles;
    private final Method getRowUid, getField, setField;
    private final Method setColor, getBackgroundColor, setBackgroundColor, getBackgroundPattern, setBackgroundPattern;

    MppNativeStyles() throws ReflectiveOperationException {
        Class<?> project = type("Project");
        Class<?> view = type("View");
        ganttChartView = type("GanttChartView");
        Class<?> tableTextStyle = type("TableTextStyle");
        Class<?> field = type("Field");
        Class<?> backgroundPattern = type("BackgroundPattern");

        fieldUndefined = field.getField("Undefined").getInt(null);
        fieldTaskName = field.getField("TaskName").getInt(null);
        solidFill = backgroundPattern.getField("SolidFill").getInt(null);
        hollow = backgroundPattern.getField("Hollow").getInt(null);

        newTableTextStyle = tableTextStyle.getConstructor(int.class);
        getDefaultView = project.getMethod("getDefaultView");
        getViews = project.getMethod("getViews");
        getViewUid = view.getMethod("getUid");
        getTableTextStyles = view.getMethod("getTableTextStyles");
        getRowUid = tableTextStyle.getMethod("getRowUid");
        getField = tableTextStyle.getMethod("getField");
        setField = tableTextStyle.getMethod("setField", int.class);
        setColor = tableTextStyle.getMethod("setColor", Color.class);
        getBackgroundColor = tableTextStyle.getMethod("getBackgroundColor");
        setBackgroundColor = tableTextStyle.getMethod("setBackgroundColor", Color.class);
        getBackgroundPattern = tableTextStyle.getMethod("getBackgroundPattern");
        setBackgroundPattern = tableTextStyle.getMethod("setBackgroundPattern", int.class);
    }

    static String normalizeColor(String value) {
        if (value == null) return null;
        if (value.isEmpty()) return "";
        if (!HEX_COLOR.matcher(value).matches()) return null;
        return value.toUpperCase(Locale.ROOT);
    }

    static boolean isValidColorValue(String value) {
        return value == null || value.isEmpty() || HEX_COLOR.matcher(value).matches();
    }

    static Color parseColor(String hex) {
        int rgb = Integer.parseInt(hex.substring(1), 16);
        return new Color((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
    }

    /**
     * Aspose.Tasks reads MPP14 TableTextStyle records whose background pattern flag (0x80) is not
     * set as {@code BackgroundPattern.Hollow} (0) even when Microsoft Project stored {@code SolidFill} (1).
     * Re-saving with {@code WriteViewData=true} then overwrites {@code pat=0}, hiding all existing
     * cell/row background colors. Restore non-transparent patterns across all views before saving.
     */
    void preserveExistingBackgroundPatterns(Object sdkProject, Path input) throws Exception {
        Object views = invoke(getViews, sdkProject);
        if (!(views instanceof Iterable<?> iterable)) return;
        Map<MppViewStyleReader.StyleKey, Integer> rawPatterns =
                MppViewStyleReader.readMpp14BackgroundPatterns(input);
        for (Object view : iterable) {
            if (view == null) continue;
            int viewUid = (int) invoke(getViewUid, view);
            @SuppressWarnings("unchecked")
            List<Object> styles = (List<Object>) invoke(getTableTextStyles, view);
            if (styles == null || styles.isEmpty()) continue;
            for (Object item : styles) {
                if (item == null) continue;
                Color bg = (Color) invoke(getBackgroundColor, item);
                if (bg == null || bg.getAlpha() != 255) continue;
                int currentPattern = (int) invoke(getBackgroundPattern, item);
                if (currentPattern != hollow) continue;
                int rowUid = (int) invoke(getRowUid, item);
                int field = (int) invoke(getField, item);
                Integer rawPattern = rawPatterns.get(new MppViewStyleReader.StyleKey(viewUid, rowUid, field));
                if (rawPattern != null && rawPattern == 0) continue;
                invoke(setBackgroundPattern, item, rawPattern != null && rawPattern > 0 ? rawPattern : solidFill);
            }
        }
    }

    void apply(Object sdkProject, Integer preferredViewUid, int taskUid, String fontColor, String backgroundColor)
            throws Exception {
        if (fontColor == null && backgroundColor == null) return;
        Object view = findTargetView(sdkProject, preferredViewUid);
        if (view == null) throw fail(MPP_WRITE_FAILED);
        @SuppressWarnings("unchecked")
        List<Object> styles = (List<Object>) invoke(getTableTextStyles, view);
        if (styles == null) throw fail(MPP_WRITE_FAILED);

        Object rowStyle = null;
        for (Object item : styles) {
            if ((int) invoke(getRowUid, item) != taskUid) continue;
            int field = (int) invoke(getField, item);
            if (field == fieldUndefined) {
                rowStyle = item;
            } else if (field == fieldTaskName) {
                // Keep a TaskName cell override from shadowing a cleared/updated row color.
                applyColors(item, fontColor, backgroundColor);
            }
        }
        if (rowStyle == null) {
            rowStyle = construct(newTableTextStyle, taskUid);
            invoke(setField, rowStyle, fieldUndefined);
            styles.add(rowStyle);
        }
        applyColors(rowStyle, fontColor, backgroundColor);
    }

    private void applyColors(Object style, String fontColor, String backgroundColor) throws Exception {
        if (fontColor != null) {
            invoke(setColor, style, fontColor.isEmpty() ? TRANSPARENT : parseColor(fontColor));
        }
        if (backgroundColor != null) {
            if (backgroundColor.isEmpty()) {
                invoke(setBackgroundColor, style, TRANSPARENT);
                invoke(setBackgroundPattern, style, hollow);
            } else {
                invoke(setBackgroundColor, style, parseColor(backgroundColor));
                invoke(setBackgroundPattern, style, solidFill);
            }
        }
    }

    private Object findTargetView(Object sdkProject, Integer preferredViewUid) throws Exception {
        Object views = invoke(getViews, sdkProject);
        if (preferredViewUid != null && views instanceof Iterable<?> iterable) {
            for (Object view : iterable) {
                if (view != null && (int) invoke(getViewUid, view) == preferredViewUid) {
                    return view;
                }
            }
        }
        Object defaultView = invoke(getDefaultView, sdkProject);
        if (defaultView != null && ganttChartView.isInstance(defaultView)) return defaultView;
        if (views instanceof Iterable<?> iterable) {
            for (Object view : iterable) {
                if (ganttChartView.isInstance(view)) return view;
            }
        }
        return defaultView;
    }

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
