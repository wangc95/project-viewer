#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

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
  } else if (std::strcmp(method, "close") == 0) {
    g_autoptr(FlValue) close_result = fl_value_new_null();
    fl_method_call_respond_success(method_call, close_result, nullptr);
    gtk_window_close(window);
    return;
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
  gtk_window_set_default_size(window, 1440, 1018);
  gtk_window_set_decorated(window, FALSE);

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
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#F5F6FA");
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
