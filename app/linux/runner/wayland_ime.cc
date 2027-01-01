// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "wayland_ime.h"

#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>

namespace {

struct WaylandIme {
  FlEngine *engine;
  GWeakRef context;
  guint signal;
  gulong hook;
  int64_t view_id = -1;
  GdkRectangle caret = {};
};

// The IM context belongs to the engine, not to a particular Flutter view.
// Exclude native dialogs and never apply coordinates from a different view.
FlView *focused_view(FlEngine *engine) {
  g_autoptr(GList) windows = gtk_window_list_toplevels();
  for (GList *item = windows; item != nullptr; item = item->next) {
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(item->data));
    if (FL_IS_VIEW(focus) && gtk_widget_has_focus(focus) &&
        fl_view_get_engine(FL_VIEW(focus)) == engine) {
      return FL_VIEW(focus);
    }
  }
  return nullptr;
}

// Flutter does not expose its GtkIMContext. GTK Wayland asks it for the
// surrounding text immediately before publishing the cursor rectangle.
// Observe that signal without handling it or reading the surrounding text.
gboolean on_retrieve(GSignalInvocationHint *, guint, const GValue *values,
                     gpointer data) {
  auto *ime = static_cast<WaylandIme *>(data);
  auto *context = GTK_IM_CONTEXT(g_value_get_object(values));
  if (!GTK_IS_IM_MULTICONTEXT(context) ||
      g_strcmp0(
          gtk_im_multicontext_get_context_id(GTK_IM_MULTICONTEXT(context)),
          "wayland") != 0) {
    return TRUE;
  }
  FlView *view = focused_view(ime->engine);
  if (view != nullptr) {
    g_weak_ref_set(&ime->context, context);
    if (fl_view_get_id(view) == ime->view_id) {
      gtk_im_context_set_cursor_location(context, &ime->caret);
    }
  }
  return TRUE;
}

void update_caret(WaylandIme *ime, const int32_t *rect) {
  ime->view_id = rect[0];
  ime->caret = {rect[1], rect[2], rect[3], rect[4]};
  FlView *view = focused_view(ime->engine);
  if (view == nullptr || fl_view_get_id(view) != ime->view_id)
    return;
  g_autoptr(GtkIMContext) context =
      GTK_IM_CONTEXT(g_weak_ref_get(&ime->context));
  if (context == nullptr)
    return;

  // GTK 3 Wayland only caches set_cursor_location. A cursor move outside
  // preedit needs a reset to commit the new location to the compositor.
  // Never reset an ongoing preedit; GTK publishes it via on_retrieve.
  g_autofree gchar *preedit = nullptr;
  gtk_im_context_get_preedit_string(context, &preedit, nullptr, nullptr);
  if (preedit == nullptr || *preedit == 0) {
    gtk_im_context_reset(context);
  }
}

void on_message(FlBasicMessageChannel *channel, FlValue *message,
                FlBasicMessageChannelResponseHandle *handle, gpointer data) {
  auto *ime = static_cast<WaylandIme *>(data);
  if (fl_value_get_type(message) == FL_VALUE_TYPE_INT32_LIST) {
    if (fl_value_get_length(message) == 5) {
      update_caret(ime, fl_value_get_int32_list(message));
    } else if (fl_value_get_length(message) == 0) {
      ime->view_id = -1;
    }
  }
  g_autoptr(FlValue) result = fl_value_new_bool(true);
  fl_basic_message_channel_respond(channel, handle, result, nullptr);
}

void dispose_ime(gpointer data) {
  auto *ime = static_cast<WaylandIme *>(data);
  g_signal_remove_emission_hook(ime->signal, ime->hook);
  g_weak_ref_clear(&ime->context);
  delete ime;
}

} // namespace
#endif

void register_wayland_ime(FlEngine *engine) {
#ifdef GDK_WINDOWING_WAYLAND
  if (!GDK_IS_WAYLAND_DISPLAY(gdk_display_get_default()))
    return;
  auto *ime = new WaylandIme();
  ime->engine = engine;
  g_weak_ref_init(&ime->context, nullptr);
  ime->signal = g_signal_lookup("retrieve-surrounding", GTK_TYPE_IM_CONTEXT);
  ime->hook =
      g_signal_add_emission_hook(ime->signal, 0, on_retrieve, ime, nullptr);
  g_autoptr(FlStandardMessageCodec) codec = fl_standard_message_codec_new();
  g_autoptr(FlBasicMessageChannel) channel = fl_basic_message_channel_new(
      fl_engine_get_binary_messenger(engine),
      "org.resonchat.resonchat/wayland_ime", FL_MESSAGE_CODEC(codec));
  fl_basic_message_channel_set_message_handler(channel, on_message, ime,
                                               dispose_ime);
#endif
}
