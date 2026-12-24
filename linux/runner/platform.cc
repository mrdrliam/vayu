#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
#include <libsecret/secret.h>
#include <string.h>
#include <sys/stat.h>

namespace {
FlValue* image(GtkWindow* window, GError** error) {
  GtkFileChooserNative* picker = gtk_file_chooser_native_new(
      "Import QR image", window, GTK_FILE_CHOOSER_ACTION_OPEN, "Open", "Cancel");
  FlValue* value = nullptr;
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(picker)) == GTK_RESPONSE_ACCEPT) {
    g_autofree gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(picker));
    struct stat info {};
    if (path && stat(path, &info) == 0 && S_ISREG(info.st_mode) && info.st_size <= 10000000) {
      g_autofree gchar* data = nullptr;
      gsize n = 0;
      if (g_file_get_contents(path, &data, &n, error) && n <= 10000000) {
        value = fl_value_new_uint8_list(reinterpret_cast<guint8*>(data), n);
      }
    } else {
      g_set_error_literal(error, G_FILE_ERROR, G_FILE_ERROR_INVAL, "Choose an image under 10 MB");
    }
  }
  g_object_unref(picker);
  return value;
}

void handle(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  const char* method = fl_method_call_get_name(call);
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlValue) value = nullptr;
  g_autoptr(FlMethodResponse) response = nullptr;
  bool pick = strcmp(method, "pick") == 0;
  if (pick) {
    value = image(GTK_WINDOW(data), &error);
  } else {
    SecretSchema* schema = secret_schema_new(
        "dev.vayulink.vayu.Profiles", SECRET_SCHEMA_NONE,
        "account", SECRET_SCHEMA_ATTRIBUTE_STRING, nullptr);
    if (strcmp(method, "load") == 0) {
      gchar* json = secret_password_lookup_sync(schema, nullptr, &error, "account", "local", nullptr);
      if (json) {
        value = fl_value_new_string(json);
        secret_password_free(json);
      }
    } else if (strcmp(method, "save") == 0) {
      const char* json = fl_value_get_string(fl_method_call_get_args(call));
      secret_password_store_sync(schema, SECRET_COLLECTION_DEFAULT, "Vayu profiles",
                                 json, nullptr, &error, "account", "local", nullptr);
    } else {
      response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    }
    secret_schema_unref(schema);
  }
  if (error) {
    response = FL_METHOD_RESPONSE(fl_method_error_response_new(
        pick ? "pick" : "vault", nullptr, nullptr));
  } else if (!response) {
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  }
  fl_method_call_respond(call, response, nullptr);
}
}  // namespace

void vayu_register(FlView* view, GtkWindow* window) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "vayu/native", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, handle, window, nullptr);
}
