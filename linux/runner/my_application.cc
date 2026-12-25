#include "my_application.h"
#include "reminders.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

namespace {
using ReminderHandle = std::shared_ptr<Reminders>;

Reminders::EventHandler reminder_events(FlMethodChannel* channel) {
  // The channel owns the service. Avoid retaining it through the callback.
  auto weak = std::shared_ptr<GWeakRef>(new GWeakRef, [](GWeakRef* ref) {
    g_weak_ref_clear(ref);
    delete ref;
  });
  g_weak_ref_init(weak.get(), channel);
  return [weak](const char* method, const std::string& id, const std::string& at) {
    g_autoptr(FlMethodChannel) channel =
        static_cast<FlMethodChannel*>(g_weak_ref_get(weak.get()));
    if (!channel) return;
    g_autoptr(FlValue) args = fl_value_new_map();
    fl_value_set_string_take(args, "id", fl_value_new_string(id.c_str()));
    fl_value_set_string_take(args, "at", fl_value_new_string(at.c_str()));
    fl_method_channel_invoke_method(channel, method, args, nullptr, nullptr, nullptr);
  };
}

void pick_ringtone(FlMethodCall* call) {
  auto app = GTK_APPLICATION(g_application_get_default());
  auto dialog = gtk_file_chooser_native_new(
      "选择闹钟铃声", gtk_application_get_active_window(app),
      GTK_FILE_CHOOSER_ACTION_OPEN, "选择", "取消");
  auto chooser = GTK_FILE_CHOOSER(dialog);
  gtk_file_chooser_set_local_only(chooser, TRUE);
  auto filter = gtk_file_filter_new();
  gtk_file_filter_set_name(filter, "音频文件（MP3、WAV、FLAC、OGG）");
  for (const auto* pattern : {"*.[mM][pP]3", "*.[wW][aA][vV]",
                               "*.[fF][lL][aA][cC]", "*.[oO][gG][gG]"}) {
    gtk_file_filter_add_pattern(filter, pattern);
  }
  gtk_file_chooser_add_filter(chooser, filter);
  gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(dialog), TRUE);
  g_signal_connect(dialog, "response", G_CALLBACK(+[](
      GtkNativeDialog* dialog, gint response, gpointer data) {
    g_autoptr(FlMethodCall) reply = FL_METHOD_CALL(data);
    g_autoptr(FlValue) result = fl_value_new_map();
    if (response == GTK_RESPONSE_ACCEPT) {
      g_autofree gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
      if (path && g_path_is_absolute(path) && g_utf8_validate(path, -1, nullptr)) {
        fl_value_set_string_take(result, "path", fl_value_new_string(path));
      }
    }
    fl_method_call_respond_success(reply, result, nullptr);
    gtk_native_dialog_destroy(dialog);
    g_object_unref(dialog);
  }), g_object_ref(call));
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(dialog));
}

void reminder_status(FlMethodCall* call, const ReminderHandle& service,
                     bool fallback = false) {
  g_autoptr(FlValue) status = fl_value_new_map();
  fl_value_set_string_take(status, "notifications",
                           fl_value_new_bool(service->available()));
  fl_value_set_string_take(status, "exact", fl_value_new_bool(true));
  if (fallback) fl_value_set_string_take(status, "soundFallback", fl_value_new_bool(true));
  fl_method_call_respond_success(call, status, nullptr);
}

void reminder_call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto service = *static_cast<ReminderHandle*>(data);
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  if (g_str_equal(method, "pickRingtone")) {
    pick_ringtone(call);
    return;
  }
  if (g_str_equal(method, "show")) {
    auto field = [args](const gchar* key, FlValueType type) -> FlValue* {
      if (!args || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) return nullptr;
      FlValue* value = fl_value_lookup_string(args, key);
      return value && fl_value_get_type(value) == type ? value : nullptr;
    };
    FlValue* key = field("id", FL_VALUE_TYPE_STRING);
    FlValue* title = field("title", FL_VALUE_TYPE_STRING);
    FlValue* body = field("body", FL_VALUE_TYPE_STRING);
    FlValue* ring = field("ring", FL_VALUE_TYPE_BOOL);
    FlValue* at = field("at", FL_VALUE_TYPE_STRING);
    FlValue* snooze = field("snooze", FL_VALUE_TYPE_INT);
    FlValue* path = field("soundPath", FL_VALUE_TYPE_STRING);
    FlValue* test = field("test", FL_VALUE_TYPE_BOOL);
    if (!key || !title || !body || !ring) {
      fl_method_call_respond_error(call, "invalid", "Invalid reminder",
                                   nullptr, nullptr);
      return;
    }
    auto reply = std::shared_ptr<FlMethodCall>(
        FL_METHOD_CALL(g_object_ref(call)), g_object_unref);
    service->show(fl_value_get_string(key), fl_value_get_string(title),
                  fl_value_get_string(body), fl_value_get_bool(ring),
                  [service, reply](bool ok, bool fallback) {
      if (ok) {
        reminder_status(reply.get(), service, fallback);
      } else {
        fl_method_call_respond_error(reply.get(), "unavailable",
                                     "Notification service unavailable",
                                     nullptr, nullptr);
      }
    }, at ? fl_value_get_string(at) : "", snooze ? fl_value_get_int(snooze) : 10,
       path ? fl_value_get_string(path) : "", test && fl_value_get_bool(test));
    return;
  }
  if (g_str_equal(method, "cancel")) {
    if (!args || fl_value_get_type(args) != FL_VALUE_TYPE_STRING) {
      fl_method_call_respond_error(call, "invalid", "Invalid reminder ID",
                                   nullptr, nullptr);
      return;
    }
    service->cancel(fl_value_get_string(args));
  } else if (g_str_equal(method, "settings")) {
    if (!g_spawn_command_line_async("gnome-control-center notifications", nullptr)) {
      fl_method_call_respond_error(call, "settings", "Cannot open notification settings",
                                   nullptr, nullptr);
      return;
    }
  } else if (!g_str_equal(method, "status")) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  reminder_status(call, service);
}
}  // namespace

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  // A second launch should focus the original planner, keeping one local writer.
  GList* windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows != nullptr) {
    gtk_window_present(GTK_WINDOW(windows->data));
    return;
  }

  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_title(window, "Dayloom");
  gtk_window_set_icon_name(window, APPLICATION_ID);

  // The Flutter frame provides the title bar and resize zones.
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_resizable(window, TRUE);
  gtk_window_set_default_size(window, 1180, 760);

  // Choose the alpha visual before realization. Opaque windows are painted
  // entirely by Flutter, so switching materials never recreates the GTK host.
  GdkVisual* visual = gdk_screen_get_rgba_visual(gtk_window_get_screen(window));
  if (visual != nullptr) {
    gtk_widget_set_visual(GTK_WIDGET(window), visual);
    gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
    g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
    gtk_css_provider_load_from_data(
        css, "window { background-color: transparent; }", -1, nullptr);
    gtk_style_context_add_provider(gtk_widget_get_style_context(GTK_WIDGET(window)),
        GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "rgba(0,0,0,0)");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Dart maps the first frame only for interactive launches.
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) appearance_codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) appearance = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dayloom/appearance", FL_METHOD_CODEC(appearance_codec));
  fl_method_channel_set_method_call_handler(
      appearance,
      [](FlMethodChannel*, FlMethodCall* call, gpointer data) {
        GtkWindow* host = GTK_WINDOW(data);
        const gchar* method = fl_method_call_get_name(call);
        if (g_strcmp0(method, "supportsTransparency") == 0) {
          GdkScreen* screen = gtk_window_get_screen(host);
          g_autoptr(FlValue) supported = fl_value_new_bool(
              gdk_screen_get_rgba_visual(screen) && gdk_screen_is_composited(screen));
          fl_method_call_respond_success(call, supported, nullptr);
        } else if (g_strcmp0(method, "setIcon") == 0) {
          const gchar* path = fl_value_get_string(fl_method_call_get_args(call));
          gtk_window_set_icon_from_file(host, path, nullptr);
          fl_method_call_respond_success(call, nullptr, nullptr);
        } else {
          fl_method_call_respond_not_implemented(call, nullptr);
        }
      }, window, nullptr);

  g_autoptr(FlMethodChannel) reminders = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dayloom/reminders", FL_METHOD_CODEC(appearance_codec));
  auto service = new ReminderHandle(std::make_shared<Reminders>(
      g_application_get_dbus_connection(application), reminder_events(reminders)));
  fl_method_channel_set_method_call_handler(
      reminders, reminder_call, service,
      [](gpointer data) { delete static_cast<ReminderHandle*>(data); });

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

  if (!g_application_get_is_remote(application) ||
      !g_strv_contains(self->dart_entrypoint_arguments, "--silent")) {
    g_application_activate(application);
  }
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
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);
  g_set_application_name("Dayloom");

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_DEFAULT_FLAGS, nullptr));
}
