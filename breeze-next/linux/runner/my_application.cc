#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Whether Breeze fills a screen of its own, as in the Steam Deck's Game Mode.
// lib/desktop/big_screen.dart decides the same way.
static gboolean fills_screen() {
  const gchar* asked = g_getenv("BREEZE_BIG_SCREEN");
  if (asked != nullptr && *asked != '\0') return g_strcmp0(asked, "0") != 0;
  const gchar* socket = g_getenv("GAMESCOPE_WAYLAND_DISPLAY");
  return (socket != nullptr && *socket != '\0') ||
         g_strcmp0(g_getenv("XDG_CURRENT_DESKTOP"), "gamescope") == 0;
}

// No title bar, and with it no shadow: Game Mode counts the shadow as part of
// the window, shrinks both to fit and sends the pointer to the wrong place.
static void fill_screen(GtkWindow* window) {
  gtk_window_set_decorated(window, FALSE);
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkMonitor* monitor = gdk_display_get_primary_monitor(display);
  if (monitor == nullptr) monitor = gdk_display_get_monitor(display, 0);
  if (monitor != nullptr) {
    GdkRectangle screen;
    gdk_monitor_get_geometry(monitor, &screen);
    gtk_window_set_default_size(window, screen.width, screen.height);
  }
  gtk_window_fullscreen(window);
}

// Breeze draws its own window buttons (lib/ui/shells/window_frame.dart). An
// empty title bar removes the system one while GTK keeps the shadow and the
// edges that resize the window.
static void own_frame(GtkWindow* window) {
  GtkWidget* no_bar = gtk_fixed_new();
  gtk_style_context_add_class(gtk_widget_get_style_context(no_bar),
                              "breeze-no-bar");
  gtk_widget_show(no_bar);
  gtk_window_set_titlebar(window, no_bar);
  gtk_style_context_add_class(gtk_widget_get_style_context(GTK_WIDGET(window)),
                              "breeze");
  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(
      css,
      ".breeze-no-bar { min-height: 0; padding: 0; margin: 0; border: none;"
      " background: none; box-shadow: none; }"
      "window.breeze { background: transparent; }"
      "window.breeze decoration { border-radius: 13px;"
      " box-shadow: 0 6px 22px rgba(0, 0, 0, 0.5); }"
      "window.breeze.maximized decoration, window.breeze.fullscreen decoration"
      " { border-radius: 0; box-shadow: none; }",
      -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      gtk_window_get_screen(window), GTK_STYLE_PROVIDER(css),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);

  const gboolean fills = fills_screen();
  if (fills) {
    fill_screen(window);
  } else {
    own_frame(window);
  }

  gtk_window_set_title(window, "Breeze");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Clear, so the rounded corners show what is behind the window.
  gdk_rgba_parse(&background_color, fills ? "#000000" : "#00000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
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
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // The window goes by this name. It has to be exactly the name of Breeze's
  // .desktop file, or KDE shows a generic icon. The application ID stays as it
  // is, because the folder with the user's library is named after it.
  g_set_prgname("breeze-desktop");

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
