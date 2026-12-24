// flutter_acrylic 1.1.4 unconditionally shows the GTK window and installs an
// opaque draw handler during registration. Dayloom uses that plugin only on
// Windows. GTK uses the runner's RGBA visual and must stay hidden at login.
// Keep all other registrations in sync with the Flutter-generated source.
#include <flutter_acrylic/flutter_acrylic_plugin.h>
#define flutter_acrylic_plugin_register_with_registrar(registrar) ((void)(registrar))
#include "flutter/generated_plugin_registrant.cc"
#undef flutter_acrylic_plugin_register_with_registrar
