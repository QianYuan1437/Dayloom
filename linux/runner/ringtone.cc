#include "ringtone.h"

#include <glib/gstdio.h>
#include <unistd.h>

#include <utility>

bool Ringtone::start(const std::string& path, std::function<void()> failed) {
  stop();
  if (!g_path_is_absolute(path.c_str()) ||
      !g_file_test(path.c_str(), G_FILE_TEST_IS_REGULAR) ||
      g_access(path.c_str(), R_OK) != 0) return false;

  // Fixed local audio pipelines only. A filename is never a URI, a shell
  // command, or part of the pipeline description. Do not follow playlists.
  g_autofree gchar* lower = g_ascii_strdown(path.c_str(), -1);
  const char* decoder = nullptr;
  if (g_str_has_suffix(lower, ".mp3")) decoder = "mpegaudioparse ! mpg123audiodec";
  if (g_str_has_suffix(lower, ".wav")) decoder = "wavparse";
  if (g_str_has_suffix(lower, ".flac")) decoder = "flacparse ! flacdec";
  if (g_str_has_suffix(lower, ".ogg")) decoder = "oggdemux ! vorbisdec";
  if (!decoder || !gst_init_check(nullptr, nullptr, nullptr)) return false;
#ifdef DAYLOOM_TEST_AUDIO
  constexpr char sink[] = "fakesink sync=true";
#else
  constexpr char sink[] = "pulsesink";
#endif
  g_autofree gchar* description = g_strdup_printf(
      "filesrc name=local ! %s ! audioconvert ! audioresample ! %s", decoder, sink);
  g_autoptr(GError) error = nullptr;
  pipeline_ = gst_parse_launch(description, &error);
  if (error || !pipeline_) {
    stop();
    return false;
  }
  g_autoptr(GstElement) source = gst_bin_get_by_name(GST_BIN(pipeline_), "local");
  g_object_set(source, "location", path.c_str(), nullptr);
  if (gst_element_set_state(pipeline_, GST_STATE_PLAYING) == GST_STATE_CHANGE_FAILURE) {
    stop();
    return false;
  }
  failed_ = std::move(failed);
  g_autoptr(GstBus) bus = gst_element_get_bus(pipeline_);
  watch_ = gst_bus_add_watch(bus, [](GstBus*, GstMessage* msg, gpointer data) -> gboolean {
    auto self = static_cast<Ringtone*>(data);
    if (GST_MESSAGE_TYPE(msg) == GST_MESSAGE_EOS) {
      if (gst_element_seek_simple(self->pipeline_, GST_FORMAT_TIME,
                                  GST_SEEK_FLAG_FLUSH, 0)) return G_SOURCE_CONTINUE;
    } else if (GST_MESSAGE_TYPE(msg) != GST_MESSAGE_ERROR) {
      return G_SOURCE_CONTINUE;
    }
    auto failed = std::move(self->failed_);
    self->watch_ = 0;
    self->stop();
    failed();
    return G_SOURCE_REMOVE;
  }, this);
  return true;
}

void Ringtone::stop() {
  if (watch_) g_source_remove(watch_);
  watch_ = 0;
  if (pipeline_) {
    gst_element_set_state(pipeline_, GST_STATE_NULL);
    gst_object_unref(pipeline_);
    pipeline_ = nullptr;
  }
  failed_ = {};
}
