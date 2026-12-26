// The engine in core/, as C sees it. See core/portable/lib.rs.
#pragma once
#include <stddef.h>
#include <stdint.h>

typedef struct FdEngine FdEngine;
typedef struct FdFace FdFace;
typedef struct { double x, y; } FdPoint;
typedef struct { int32_t yes, no; _Bool grave; } FdChoice;
typedef struct { float eyes, joy, look_x, look_y, tilt, size, smile, mouth, red, green, blue; } FdPose;

FdEngine *fd_new(void);
void fd_free(FdEngine *e);
void fd_event(FdEngine *e, const uint8_t *json, size_t len, const uint8_t *picture, size_t picture_len);
void fd_line(FdEngine *e, const uint8_t *line, size_t len);
int32_t fd_next(FdEngine *e, const uint8_t **out, size_t *len);
int64_t fd_called(const uint8_t *text, size_t len);
_Bool fd_asks(const uint8_t *text, size_t len);
int32_t fd_objects(const uint8_t *text, size_t len);
_Bool fd_unfinished(const uint8_t *text, size_t len);
int32_t fd_nods(const uint8_t *text, size_t len);
int32_t fd_answers(const uint8_t *text, size_t len, _Bool grave);
int32_t fd_focus(const uint8_t *text, size_t len);
size_t fd_dictate(const uint8_t *json, size_t len, uint8_t *out, size_t room);
size_t fd_ways(const uint8_t *json, size_t len, uint8_t *out, size_t room);
int32_t fd_reports(const uint8_t *text, size_t len);
int32_t fd_tour(const uint8_t *text, size_t len);
size_t fd_draw(const uint8_t *item, size_t len, double w, double h, uint8_t *out, size_t room);
_Bool fd_later(const uint8_t *text, size_t len);
int32_t fd_strict(const uint8_t *text, size_t len);
_Bool fd_browser(const uint8_t *bundle, size_t len);
FdChoice fd_choice(const uint8_t *bundle, size_t bundle_len, const uint8_t *text, size_t len, const uint8_t *names, size_t names_len);
_Bool fd_alike(const uint8_t *a, size_t a_len, const uint8_t *b, size_t b_len);
_Bool fd_hushes(const uint8_t *text, size_t len);
_Bool fd_hindi(const uint8_t *text, size_t len);
size_t fd_shown(const uint8_t *text, size_t len, const uint8_t *ask, size_t ask_len, uint8_t *out, size_t room);
size_t fd_after_own(const uint8_t *text, size_t len, const uint8_t *own, size_t own_len);
_Bool fd_wipes(const uint8_t *text, size_t len);
int32_t fd_wish(const uint8_t *text, size_t len);
size_t fd_helper(const uint8_t *agent, size_t agent_len, const uint8_t *from, size_t from_len, const uint8_t *json, size_t len, uint8_t *out, size_t room);
uint64_t fd_glide_time(double x0, double y0, double x1, double y1);
FdPoint fd_glide(double x0, double y0, double x1, double y1, double part);
FdFace *fd_face_new(void);
FdPose fd_face_step(FdFace *f, float dt, uint32_t mood, float look_x, float look_y, float voice, float speech);
