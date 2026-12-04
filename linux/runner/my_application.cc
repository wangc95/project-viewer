#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include <algorithm>
#include <cmath>
#include <cstring>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  FlMethodChannel* file_channel;
  GPtrArray* pending_files;
  gboolean files_ready;
  gint64 startup_time;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

struct WindowGeometry {
  gint width = 1200;
  gint height = 760;
  gint minimum_width = 640;
  gint minimum_height = 480;
  GdkEvent* resize_press = nullptr;
  gint64 press_time = 0;
};

static WindowGeometry* window_geometry(GtkWidget* widget) {
  return static_cast<WindowGeometry*>(g_object_get_data(
      G_OBJECT(widget), "projectviewer-window-geometry"));
}

static gchar* window_geometry_path() {
  return g_build_filename(g_get_user_config_dir(), "projectviewer",
                           "window.ini", nullptr);
}

static void restore_window_geometry(GtkWindow* window) {
  auto* geometry = new WindowGeometry();
  g_object_set_data_full(G_OBJECT(window), "projectviewer-window-geometry",
      geometry, [](gpointer data) {
        auto* geometry = static_cast<WindowGeometry*>(data);
        g_clear_pointer(&geometry->resize_press, gdk_event_free);
        delete geometry;
      });

  if (g_strcmp0(g_getenv("PROJECTVIEWER_SMOKE_TEST"), "1") != 0) {
    g_autofree gchar* path = window_geometry_path();
    g_autoptr(GKeyFile) settings = g_key_file_new();
    if (g_key_file_load_from_file(settings, path, G_KEY_FILE_NONE, nullptr)) {
      const gint width = g_key_file_get_integer(settings, "Window", "width", nullptr);
      const gint height = g_key_file_get_integer(settings, "Window", "height", nullptr);
      if (width >= 640 && height >= 480 && width <= 32768 && height <= 32768) {
        geometry->width = width;
        geometry->height = height;
      }
    }
  }

  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkMonitor* monitor = gdk_display_get_primary_monitor(display);
  if (monitor == nullptr && gdk_display_get_n_monitors(display) > 0) {
    monitor = gdk_display_get_monitor(display, 0);
  }
  if (monitor != nullptr) {
    GdkRectangle area;
    gdk_monitor_get_workarea(monitor, &area);
    if (area.width > 0 && area.height > 0) {
      geometry->minimum_width = std::min(640, area.width);
      geometry->minimum_height = std::min(480, area.height);
      geometry->width = std::min(std::max(geometry->width, geometry->minimum_width), area.width);
      geometry->height = std::min(std::max(geometry->height, geometry->minimum_height), area.height);
    }
  }
  GdkGeometry limits = {};
  limits.min_width = geometry->minimum_width;
  limits.min_height = geometry->minimum_height;
  gtk_window_set_geometry_hints(window, nullptr, &limits, GDK_HINT_MIN_SIZE);
  gtk_window_set_default_size(window, geometry->width, geometry->height);
}

static void save_window_geometry(GtkWidget* widget) {
  if (g_strcmp0(g_getenv("PROJECTVIEWER_SMOKE_TEST"), "1") == 0) return;
  auto* geometry = window_geometry(widget);
  if (geometry == nullptr) return;

  g_autoptr(GKeyFile) settings = g_key_file_new();
  g_key_file_set_integer(settings, "Window", "width", geometry->width);
  g_key_file_set_integer(settings, "Window", "height", geometry->height);
  g_autofree gchar* path = window_geometry_path();
  g_autofree gchar* directory = g_path_get_dirname(path);
  g_autoptr(GError) error = nullptr;
  if (g_mkdir_with_parents(directory, 0700) != 0 ||
      !g_key_file_save_to_file(settings, path, &error)) {
    g_warning("Failed to save window size: %s",
              error != nullptr ? error->message : "configuration directory is unavailable");
  }
}

static void update_window_geometry(GtkWidget* widget, gint width, gint height) {
  auto* geometry = window_geometry(widget);
  GdkWindow* window = gtk_widget_get_window(widget);
  if (geometry != nullptr && window != nullptr &&
      gtk_widget_get_mapped(widget) &&
      (gdk_window_get_state(window) &
       (GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN |
        GDK_WINDOW_STATE_ICONIFIED)) == 0 &&
      width >= geometry->minimum_width &&
      height >= geometry->minimum_height) {
    geometry->width = width;
    geometry->height = height;
  }
}

static gboolean window_configure_cb(GtkWidget* widget, GdkEventConfigure* event,
                                     gpointer user_data) {
  (void)user_data;
  update_window_geometry(widget, event->width, event->height);
  return FALSE;
}

static gboolean window_delete_cb(GtkWidget* widget, GdkEvent*, gpointer) {
  update_window_geometry(widget, gtk_widget_get_allocated_width(widget),
                          gtk_widget_get_allocated_height(widget));
  // Flutter can exit during teardown, so persist before destroying the view.
  save_window_geometry(widget);
  return FALSE;
}

static gboolean window_is_expanded(GtkWindow* window) {
  GdkWindow* native_window = gtk_widget_get_window(GTK_WIDGET(window));
  return native_window != nullptr &&
      (gdk_window_get_state(native_window) &
       (GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN)) != 0;
}

static void update_window_corners(GtkWidget* widget) {
  GdkWindow* window = gtk_widget_get_window(widget);
  if (window == nullptr) return;

  const gint width = gtk_widget_get_allocated_width(widget);
  const gint height = gtk_widget_get_allocated_height(widget);
  const gboolean expanded = window_is_expanded(GTK_WINDOW(widget));
  const gint radius = std::min({12, width / 2, height / 2});
  cairo_region_t* region = nullptr;
  if (!expanded && radius > 0) {
    region = cairo_region_create();
    for (gint y = 0; y < height; ++y) {
      const double dy = y < radius ? radius - y - 0.5
          : y >= height - radius ? y - (height - radius) + 0.5 : 0.0;
      const gint inset = dy > 0.0
          ? static_cast<gint>(std::ceil(radius - std::sqrt(radius * radius - dy * dy)))
          : 0;
      const cairo_rectangle_int_t row = {inset, y, width - 2 * inset, 1};
      cairo_region_union_rectangle(region, &row);
    }
  }

  GdkDisplay* display = gtk_widget_get_display(widget);
  if (gdk_display_supports_shapes(display)) {
    gdk_window_shape_combine_region(window, region, 0, 0);
  }
  if (gdk_display_supports_input_shapes(display)) {
    gtk_widget_input_shape_combine_region(widget, region);
  }
  gdk_window_set_opaque_region(window, region);
  if (region != nullptr) cairo_region_destroy(region);
}

static gboolean window_state_cb(GtkWidget* widget, GdkEventWindowState* event,
                                 gpointer user_data) {
  (void)user_data;
  update_window_corners(widget);
  auto* channel = static_cast<FlMethodChannel*>(g_object_get_data(
      G_OBJECT(widget), "projectviewer-window-channel"));
  if (channel != nullptr) {
    g_autoptr(FlValue) expanded = fl_value_new_bool(
        (event->new_window_state &
         (GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN)) != 0);
    fl_method_channel_invoke_method(channel, "expandedChanged", expanded,
                                    nullptr, nullptr, nullptr);
  }
  return FALSE;
}

// Handles the custom Flutter title bar controls after GTK decorations are hidden.
static void window_method_call_cb(FlMethodChannel* channel,
                                  FlMethodCall* method_call,
                                  gpointer user_data) {
  (void)channel;
  GtkWindow* window = GTK_WINDOW(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlValue) result = nullptr;

  if (std::strcmp(method, "minimize") == 0) {
    gtk_window_iconify(window);
  } else if (std::strcmp(method, "toggleMaximize") == 0) {
    const gboolean maximize = !gtk_window_is_maximized(window);
    if (maximize) {
      gtk_window_maximize(window);
    } else {
      gtk_window_unmaximize(window);
    }
    result = fl_value_new_bool(maximize);
  } else if (std::strcmp(method, "isMaximized") == 0) {
    result = fl_value_new_bool(gtk_window_is_maximized(window));
  } else if (std::strcmp(method, "isExpanded") == 0) {
    result = fl_value_new_bool(window_is_expanded(window));
  } else if (std::strcmp(method, "close") == 0) {
    g_autoptr(FlValue) close_result = fl_value_new_null();
    fl_method_call_respond_success(method_call, close_result, nullptr);
    gtk_window_close(window);
    return;
  } else if (std::strcmp(method, "startResize") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    const gchar* corner = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_STRING
        ? fl_value_get_string(args) : "";
    GdkWindowEdge edge;
    if (std::strcmp(corner, "topLeft") == 0) edge = GDK_WINDOW_EDGE_NORTH_WEST;
    else if (std::strcmp(corner, "topRight") == 0) edge = GDK_WINDOW_EDGE_NORTH_EAST;
    else if (std::strcmp(corner, "bottomLeft") == 0) edge = GDK_WINDOW_EDGE_SOUTH_WEST;
    else if (std::strcmp(corner, "bottomRight") == 0) edge = GDK_WINDOW_EDGE_SOUTH_EAST;
    else {
      fl_method_call_respond_error(method_call, "invalid_argument",
                                   "Unknown resize corner", nullptr, nullptr);
      return;
    }
    auto* geometry = window_geometry(GTK_WIDGET(window));
    if (!window_is_expanded(window) && geometry->resize_press != nullptr &&
        g_get_monotonic_time() - geometry->press_time < G_TIME_SPAN_SECOND) {
      GdkEvent* press = geometry->resize_press;
      gdouble root_x = 0;
      gdouble root_y = 0;
      GdkDevice* device = gdk_event_get_device(press);
      if (device != nullptr && gdk_event_get_root_coords(press, &root_x, &root_y)) {
        gdk_window_begin_resize_drag_for_device(
            gtk_widget_get_window(GTK_WIDGET(window)), edge, device, 1,
            static_cast<gint>(root_x), static_cast<gint>(root_y),
            gdk_event_get_time(press));
      }
      g_clear_pointer(&geometry->resize_press, gdk_event_free);
    }
  } else if (std::strcmp(method, "startDrag") == 0) {
    GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
    GdkSeat* seat = gdk_display_get_default_seat(display);
    GdkDevice* pointer = seat != nullptr ? gdk_seat_get_pointer(seat) : nullptr;
    if (pointer != nullptr) {
      gint root_x = 0;
      gint root_y = 0;
      gdk_device_get_position(pointer, nullptr, &root_x, &root_y);
      gtk_window_begin_move_drag(window, 1, root_x, root_y, GDK_CURRENT_TIME);
    }
  } else {
    fl_method_call_respond_error(method_call, "not_implemented",
                                 "Unknown window action", nullptr, nullptr);
    return;
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond_success(method_call, result, &error)) {
    g_warning("Failed to respond to window action: %s", error->message);
  }
}

// Dart starts listening after its first frame, so early desktop opens are queued.
static void file_method_call_cb(FlMethodChannel* channel,
                                FlMethodCall* method_call,
                                gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  if (std::strcmp(fl_method_call_get_name(method_call), "ready") != 0) {
    fl_method_call_respond_not_implemented(method_call, nullptr);
    return;
  }
  self->files_ready = TRUE;
  g_autoptr(FlValue) paths = fl_value_new_list();
  for (guint i = 0; i < self->pending_files->len; ++i) {
    fl_value_append_take(paths, fl_value_new_string(
        static_cast<const gchar*>(g_ptr_array_index(self->pending_files, i))));
  }
  g_ptr_array_set_size(self->pending_files, 0);
  fl_method_call_respond_success(method_call, paths, nullptr);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));

  // Test the actual native renderer without opening a window on the user's desktop.
  if (g_strcmp0(g_getenv("PROJECTVIEWER_SMOKE_TEST"), "1") == 0) {
    g_print("PROJECTVIEWER_FIRST_FRAME_RENDERED startup_ms=%.1f\n",
            (g_get_monotonic_time() - self->startup_time) / 1000.0);
    g_timeout_add(300, [](gpointer app) -> gboolean {
      g_application_quit(G_APPLICATION(app));
      return G_SOURCE_REMOVE;
    }, self);
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* existing = gtk_application_get_active_window(GTK_APPLICATION(self));
  if (existing != nullptr) {
    gtk_window_present(existing);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  restore_window_geometry(window);
  gtk_window_set_decorated(window, FALSE);
  GdkVisual* visual = gdk_screen_get_rgba_visual(
      gtk_widget_get_screen(GTK_WIDGET(window)));
  if (visual != nullptr) gtk_widget_set_visual(GTK_WIDGET(window), visual);
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
  g_signal_connect(window, "realize", G_CALLBACK(+[](GtkWidget* widget, gpointer) {
    update_window_corners(widget);
  }), nullptr);
  g_signal_connect(window, "size-allocate",
      G_CALLBACK(+[](GtkWidget* widget, GtkAllocation* allocation, gpointer) {
        update_window_geometry(widget, allocation->width, allocation->height);
        update_window_corners(widget);
      }), nullptr);
  g_signal_connect(window, "delete-event", G_CALLBACK(window_delete_cb), nullptr);
  g_signal_connect(window, "window-state-event", G_CALLBACK(window_state_cb),
                   nullptr);
  g_signal_connect(window, "configure-event", G_CALLBACK(window_configure_cb),
                   nullptr);
  g_signal_connect(window, "destroy", G_CALLBACK(+[](GtkWidget* widget, gpointer) {
    save_window_geometry(widget);
  }), nullptr);

  // Capture the native press before Flutter handles it, retaining the Wayland grab.
  GtkGesture* resize_gesture = gtk_gesture_multi_press_new(GTK_WIDGET(window));
  gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(resize_gesture), 1);
  gtk_event_controller_set_propagation_phase(
      GTK_EVENT_CONTROLLER(resize_gesture), GTK_PHASE_CAPTURE);
  g_signal_connect(resize_gesture, "pressed",
      G_CALLBACK(+[](GtkGestureMultiPress* gesture, gint, gdouble, gdouble,
                     gpointer data) {
        auto* geometry = window_geometry(GTK_WIDGET(data));
        const GdkEvent* event = gtk_gesture_get_last_event(GTK_GESTURE(gesture),
            gtk_gesture_single_get_current_sequence(GTK_GESTURE_SINGLE(gesture)));
        g_clear_pointer(&geometry->resize_press, gdk_event_free);
        if (event != nullptr && event->type == GDK_BUTTON_PRESS) {
          geometry->resize_press = gdk_event_copy(event);
          geometry->press_time = g_get_monotonic_time();
        }
      }), window);
  g_signal_connect(resize_gesture, "released",
      G_CALLBACK(+[](GtkGestureMultiPress*, gint, gdouble, gdouble, gpointer data) {
        auto* geometry = window_geometry(GTK_WIDGET(data));
        g_clear_pointer(&geometry->resize_press, gdk_event_free);
      }), window);
  g_object_set_data_full(G_OBJECT(window), "projectviewer-resize-gesture",
                         resize_gesture, g_object_unref);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "ProjectViewer");

  g_autoptr(FlDartProject) project = fl_dart_project_new();

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Flutter clips the outer surface on compositors without window shapes.
  gdk_rgba_parse(&background_color, "#00000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) window_codec =
      fl_standard_method_codec_new();
  FlMethodChannel* window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "projectviewer/window", FL_METHOD_CODEC(window_codec));
  fl_method_channel_set_method_call_handler(window_channel,
                                            window_method_call_cb, window,
                                            nullptr);
  g_object_set_data_full(G_OBJECT(window), "projectviewer-window-channel",
                         window_channel, g_object_unref);

  self->file_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "projectviewer/files", FL_METHOD_CODEC(window_codec));
  fl_method_channel_set_method_call_handler(self->file_channel,
                                            file_method_call_cb, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// GApplication forwards file-manager opens to the running process over D-Bus.
static void my_application_open(GApplication* application, GFile** files,
                                gint n_files, const gchar* hint) {
  (void)hint;
  MyApplication* self = MY_APPLICATION(application);
  g_autoptr(FlValue) paths = fl_value_new_list();
  for (gint i = 0; i < n_files; ++i) {
    g_autofree gchar* path = g_file_get_path(files[i]);
    if (path == nullptr) continue;
    if (self->files_ready) {
      fl_value_append_take(paths, fl_value_new_string(path));
    } else {
      g_ptr_array_add(self->pending_files, g_strdup(path));
    }
  }
  g_application_activate(application);
  if (self->files_ready && fl_value_get_length(paths) > 0) {
    fl_method_channel_invoke_method(self->file_channel, "openFiles", paths,
                                    nullptr, nullptr, nullptr);
  }
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_object(&self->file_channel);
  g_clear_pointer(&self->pending_files, g_ptr_array_unref);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->open = my_application_open;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->startup_time = g_get_monotonic_time();
  self->pending_files = g_ptr_array_new_with_free_func(g_free);
}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     static_cast<GApplicationFlags>(
                                         G_APPLICATION_HANDLES_OPEN |
                                         (g_strcmp0(g_getenv("PROJECTVIEWER_SMOKE_TEST"), "1") == 0
                                              ? G_APPLICATION_NON_UNIQUE : 0)),
                                     nullptr));
}
