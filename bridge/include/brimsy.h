// C-ABI von bridge/src/ffi.rs.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct Engine BrimsyEngine;

typedef struct {
    uint32_t op, flags;
    float a[8];
    float color[4];
    float color2[4];
    uint32_t off, len;
} BrimsyCmd;

typedef struct {
    uint32_t kind;
    float p[6];
} BrimsySeg;

typedef struct {
    const BrimsyCmd *cmds;
    size_t n_cmds;
    const BrimsySeg *segs;
    size_t n_segs;
    const uint8_t *text;
    size_t n_text;
} BrimsyDrawList;

typedef struct {
    float w, h, fps;
    double next_wake;
    uint32_t resting, open, open_settings, wants_keys;
    uint32_t glass, light;
    float body_w, body_h, radius;
    uint32_t away, aside_watch, rev;
    uint32_t eq;
    float eq_x, eq_y;
    uint32_t term;
    float term_x, term_y, term_w, term_h, term_full_w, term_full_h;
    float shoulder, shoulder_h;
    uint32_t dim;
} BrimsyFrame;

typedef void (*BrimsyWake)(void *ctx);
typedef void (*BrimsyMeasure)(void *ctx, const uint8_t *text, size_t len, float size, uint32_t weight,
                              uint32_t tabular, float max_w, uint32_t wrap, float *w, float *h);

// Die Einstellungsdatei; die Antworten mit brimsy_string_free freigeben.
char *brimsy_settings_export(BrimsyEngine *e);
char *brimsy_settings_import(BrimsyEngine *e, const uint8_t *bytes, size_t len);

// Kalender per iCal-Adresse: Swift ruft ab und verschlüsselt (auf einem
// eigenen Thread) und legt die Bytes mit brimsy_bytes_put ab.
// Abruf: HTTP-Status (bei Umleitung liegt das Ziel ab), -1 Zeit um,
// -2 kein Netz, -3 zu groß, -4 sonst.
typedef int32_t (*BrimsyFetch)(const uint8_t *url, size_t len, double timeout, uint64_t max, void *out);
typedef bool (*BrimsyCrypt)(const uint8_t *data, size_t len, bool seal, void *out);
void brimsy_set_calendar_hooks(BrimsyFetch fetch, BrimsyCrypt crypt);
void brimsy_bytes_put(void *out, const uint8_t *data, size_t len);
void brimsy_calendars_start(BrimsyEngine *e);
// 0 eingetragen, 1 keine Adresse, 2 nicht https, 3 schon da, 4 voll.
int32_t brimsy_calendar_add(BrimsyEngine *e, const uint8_t *address, size_t len);

int32_t brimsy_helper(int32_t argc, const char *const *argv);
BrimsyEngine *brimsy_new(const char *exe, const char *lang, bool twelve_hours, double now,
                         BrimsyWake wake, BrimsyMeasure measure, void *ctx);
bool brimsy_listen(BrimsyEngine *e);
/* Sagt, ob gerade ein Bildschirmfoto gewählt wird; gefragt nur, wenn die offene Notch schließen will. */
void brimsy_set_snip(BrimsyEngine *e, bool (*snipping)(void));
BrimsyFrame brimsy_frame(BrimsyEngine *e, double now, double wall, double idle);
BrimsyDrawList brimsy_draw_list(BrimsyEngine *e, uint32_t surface);
void brimsy_set_max_width(BrimsyEngine *e, float w);
bool brimsy_pointer(BrimsyEngine *e, uint32_t event, float x, float y);
void brimsy_swipe(BrimsyEngine *e, bool forward);
void brimsy_input_activity(BrimsyEngine *e);
void brimsy_command(BrimsyEngine *e, const char *json);
char *brimsy_state(BrimsyEngine *e);
/* Was gerade zu sehen ist (Szene, Besuch, Meldung), für --selftest. */
char *brimsy_probe(BrimsyEngine *e);
void brimsy_string_free(char *s);
void brimsy_preview(BrimsyEngine *e, const char *kind, const char *tint, uint32_t state, double t);
const uint8_t *brimsy_image(BrimsyEngine *e, uint32_t surface, uint32_t n, uint64_t *id, uint32_t *w, uint32_t *h);
void brimsy_put_image(BrimsyEngine *e, const char *kind, const char *key, uint32_t w, uint32_t h, const uint8_t *pixels);
char *brimsy_requests(BrimsyEngine *e);
uint32_t brimsy_step_value(uint32_t value, bool up, uint32_t min, uint32_t max, uint32_t step);
float brimsy_shoulder(float radius);
int32_t brimsy_follow_stay(const char *json);
size_t brimsy_outline(float w, float h, float radius, BrimsySeg *out, size_t cap);
size_t brimsy_equalizer(float *out, size_t cap);

/* HID++ über Bluetooth LE (Logitech), Berichte mit 18 Byte; siehe bridge/src/hidpp.rs. */
typedef struct {
    uint8_t kind, index;
    uint8_t params[3];
} BrimsyHidpp;
void brimsy_hidpp_find(uint16_t feature, uint8_t sw, uint8_t *out);
void brimsy_hidpp_status(uint16_t feature, uint8_t index, uint8_t sw, uint8_t *out);
BrimsyHidpp brimsy_hidpp_read(const uint8_t *data, size_t len, const uint8_t *asked);
int32_t brimsy_hidpp_charging(uint16_t feature, const uint8_t *params);
void brimsy_set_screen(BrimsyEngine *e, float w, float h, float scale);
