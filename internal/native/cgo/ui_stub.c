/*
 * No-op UI layer for headless hardware (e.g. AweSun Q1: no LCD, no touch).
 * Built only when NO_UI is defined; provides every jetkvm_ui_* / indev
 * symbol that the Go side links against so Go code needs no changes.
 */
#include <stddef.h>
#include "ctrl.h"

void jetkvm_set_indev_handler(jetkvm_indev_handler_t *handler) { (void)handler; }
const char *jetkvm_ui_event_code_to_name(int code) { (void)code; return ""; }

void jetkvm_ui_init(u_int16_t rotation) { (void)rotation; }
void jetkvm_ui_tick() {}
void jetkvm_ui_set_rotation(u_int16_t rotation) { (void)rotation; }

void jetkvm_ui_set_var(const char *name, const char *value) { (void)name; (void)value; }
const char *jetkvm_ui_get_var(const char *name) { (void)name; return ""; }
const char *jetkvm_ui_get_current_screen() { return ""; }
void jetkvm_ui_load_screen(const char *obj_name) { (void)obj_name; }

/* 1 = "text unchanged", so the Go side treats it as a successful no-op */
int jetkvm_ui_set_text(const char *obj_name, const char *text) { (void)obj_name; (void)text; return 1; }
void jetkvm_ui_set_image(const char *obj_name, const char *image_name) { (void)obj_name; (void)image_name; }
void jetkvm_ui_add_state(const char *obj_name, const char *state_name) { (void)obj_name; (void)state_name; }
void jetkvm_ui_clear_state(const char *obj_name, const char *state_name) { (void)obj_name; (void)state_name; }
void jetkvm_ui_fade_in(const char *obj_name, u_int32_t duration) { (void)obj_name; (void)duration; }
void jetkvm_ui_fade_out(const char *obj_name, u_int32_t duration) { (void)obj_name; (void)duration; }
void jetkvm_ui_set_opacity(const char *obj_name, u_int8_t opacity) { (void)obj_name; (void)opacity; }
int jetkvm_ui_add_flag(const char *obj_name, const char *flag_name) { (void)obj_name; (void)flag_name; return 0; }
int jetkvm_ui_clear_flag(const char *obj_name, const char *flag_name) { (void)obj_name; (void)flag_name; return 0; }

const char *jetkvm_ui_get_lvgl_version() { return "none (NO_UI build)"; }
