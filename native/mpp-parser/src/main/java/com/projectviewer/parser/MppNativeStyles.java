package com.projectviewer.parser;

import static com.projectviewer.parser.MppTaskWriter.Code.MPP_WRITE_FAILED;
import static com.projectviewer.parser.MppTaskWriter.fail;

import java.awt.Color;
import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.UndeclaredThrowableException;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;

/** Native task row font and background color edits via Aspose.Tasks TableTextStyle. */
final class MppNativeStyles {
    private static final Pattern HEX_COLOR = Pattern.compile("^#[0-9A-Fa-f]{6}$");
    private static final Color TRANSPARENT = new Color(0, 0, 0, 0);

    private final Class<?> ganttChartView;
    private final int fieldUndefined, fieldTaskName, solidFill, hollow;
    private final Constructor<?> newTableTextStyle;
    private final Method getDefaultView, getViews, getTableTextStyles;
    private final Method getRowUid, getField, setField;
    private final Method setColor, setBackgroundColor, setBackgroundPattern;

    MppNativeStyles() throws ReflectiveOperationException {
        Class<?> project = type("Project");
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
        getTableTextStyles = ganttChartView.getMethod("getTableTextStyles");
        getRowUid = tableTextStyle.getMethod("getRowUid");
        getField = tableTextStyle.getMethod("getField");
        setField = tableTextStyle.getMethod("setField", int.class);
        setColor = tableTextStyle.getMethod("setColor", Color.class);
        setBackgroundColor = tableTextStyle.getMethod("setBackgroundColor", Color.class);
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

    void apply(Object sdkProject, int taskUid, String fontColor, String backgroundColor) throws Exception {
        if (fontColor == null && backgroundColor == null) return;
        Object view = findGanttView(sdkProject);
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

    private Object findGanttView(Object sdkProject) throws Exception {
        Object defaultView = invoke(getDefaultView, sdkProject);
        if (defaultView != null && ganttChartView.isInstance(defaultView)) return defaultView;
        Object views = invoke(getViews, sdkProject);
        if (views instanceof Iterable<?> iterable) {
            for (Object view : iterable) {
                if (ganttChartView.isInstance(view)) return view;
            }
        }
        return null;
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
