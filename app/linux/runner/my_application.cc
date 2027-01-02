#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "wayland_ime.h"

struct _MyApplication {
  GtkApplication parent_instance;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void window_method_call_cb(FlMethodChannel* channel,
                                  FlMethodCall* method_call,
                                  gpointer user_data) {
  GtkWindow* window = GTK_WINDOW(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "minimize") == 0) {
    gtk_window_iconify(window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "toggleMaximize") == 0) {
    if (gtk_window_is_maximized(window)) {
      gtk_window_unmaximize(window);
    } else {
      gtk_window_maximize(window);
    }
    g_autoptr(FlValue) result =
        fl_value_new_bool(gtk_window_is_maximized(window));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "close") == 0) {
    gtk_window_close(window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "isMaximized") == 0) {
    g_autoptr(FlValue) result =
        fl_value_new_bool(gtk_window_is_maximized(window));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "beginMoveDrag") == 0 ||
             g_strcmp0(method, "beginResizeDrag") == 0) {
    GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
    GdkDisplay* display = gdk_window != nullptr
                              ? gdk_window_get_display(gdk_window)
                              : gdk_display_get_default();
    GdkSeat* seat =
        display != nullptr ? gdk_display_get_default_seat(display) : nullptr;
    GdkDevice* pointer = seat != nullptr ? gdk_seat_get_pointer(seat) : nullptr;
    gint x = 0;
    gint y = 0;
    if (pointer != nullptr) {
      gdk_device_get_position(pointer, nullptr, &x, &y);
    }
    const guint32 time = gtk_get_current_event_time();
    if (g_strcmp0(method, "beginMoveDrag") == 0) {
      gtk_window_begin_move_drag(window, 1, x, y, time);
    } else if (!gtk_window_is_maximized(window)) {
      FlValue* arg = fl_method_call_get_args(method_call);
      if (arg != nullptr && fl_value_get_type(arg) == FL_VALUE_TYPE_INT) {
        const auto edge = fl_value_get_int(arg);
        if (edge >= GDK_WINDOW_EDGE_NORTH_WEST &&
            edge <= GDK_WINDOW_EDGE_SOUTH_EAST) {
          gtk_window_begin_resize_drag(window, static_cast<GdkWindowEdge>(edge),
                                       1, x, y, time);
        }
      }
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to window method: %s", error->message);
  }
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GList* windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows != nullptr) {
    gtk_window_present(GTK_WINDOW(windows->data));
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // ResonChat paints its own compact Material 3 title bar in Flutter, so the
  // GTK client-side header bar is removed. Keep the window title for the
  // compositor, task switcher and accessibility.
  gtk_window_set_title(window, "ResonChat");
  gtk_window_set_decorated(window, FALSE);

  // debug_mobile.sh starts at phone dimensions to preview the mobile layout.
  gint window_width = 1280;
  gint window_height = 720;
  if (g_getenv("RESONCHAT_FORCE_MOBILE_LAYOUT") != nullptr) {
    window_width = 390;
    window_height = 844;
  }
  gtk_window_set_default_size(window, window_width, window_height);

  g_autoptr(FlDartProject) project = fl_dart_project_new();

  // Set the theme fallback first so it cannot replace the portable icon.
  // GTK can omit the 512px PNG from _NET_WM_ICON on X11. The 192px asset
  // fits in one standard X11 property request even as uncompressed ARGB.
  gtk_window_set_default_icon_name(APPLICATION_ID);
  {
    const gchar* assets = fl_dart_project_get_assets_path(project);
    g_autofree gchar* icon_path =
        g_build_filename(assets, "assets", "icons", "app_icon_192.png",
                         nullptr);
    if (g_file_test(icon_path, G_FILE_TEST_IS_REGULAR)) {
      GError* icon_error = nullptr;
      if (!gtk_window_set_icon_from_file(window, icon_path, &icon_error)) {
        g_warning("failed to set window icon: %s",
                  icon_error != nullptr ? icon_error->message : "unknown");
        g_clear_error(&icon_error);
      }
    }
  }

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  g_autoptr(FlStandardMethodCodec) window_codec =
      fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "org.resonchat.resonchat/window", FL_METHOD_CODEC(window_codec));
  fl_method_channel_set_method_call_handler(
      window_channel, window_method_call_cb, g_object_ref(window),
      g_object_unref);

  register_wayland_ime(fl_view_get_engine(view));
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// app_links observes command-line signals, including subsequent launches.
static gint my_application_command_line(GApplication* application,
                                        GApplicationCommandLine*) {
  g_application_activate(application);
  return 0;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
  // Register the plugin before the first command-line signal.
  my_application_activate(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->command_line = my_application_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_COMMAND_LINE, nullptr));
}
