/* The thin layer between Blood and LuaJIT: opening a Lua state, running files in it, handing over function addresses. */
/* For sigaction. */
#define _POSIX_C_SOURCE 200809L
#include <malloc.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "lstrpack.h"

#define BL(ret, name, args) extern ret name args;
#include "bridge.def"
#undef BL

/* Thread entries of crew.blood and jobs.blood. */
extern void bl_toil(uint64_t);
extern void bl_do_jobs(uint64_t);
void lu_enter(int32_t what, uint64_t kit) { if (what) bl_do_jobs(kit); else bl_toil(kit); }

/* Ctrl+C and the wish of the system to stop the server. The second one ends it at once. */
static volatile sig_atomic_t stop_signal;
static void note_signal(int number) { stop_signal = number; }
void lu_watch_signals(void) {
	struct sigaction how = { .sa_handler = note_signal, .sa_flags = SA_RESETHAND };
	sigemptyset(&how.sa_mask);
	sigaction(SIGINT, &how, NULL);
	sigaction(SIGTERM, &how, NULL);
}
int32_t lu_stop_signal(void) { return stop_signal; }

/* Tells systemd how the server is doing, as sd_notify(3) describes. Without systemd there is nobody to tell. */
void lu_notify(const uint8_t *text, size_t n) {
	const char *to = getenv("NOTIFY_SOCKET");
	struct sockaddr_un where = { .sun_family = AF_UNIX };
	size_t length = to ? strlen(to) : 0;
	if (length < 2 || length >= sizeof where.sun_path || (to[0] != '/' && to[0] != '@')) return;
	memcpy(where.sun_path, to, length);
	if (to[0] == '@') where.sun_path[0] = 0;
	int s = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
	if (s < 0) return;
	/* A message that gets lost is not worth stopping for: systemd acts when none arrive. */
	(void)!sendto(s, text, n, MSG_NOSIGNAL | MSG_DONTWAIT, (struct sockaddr *)&where, offsetof(struct sockaddr_un, sun_path) + length);
	close(s);
}

/* The allocator keeps freed memory for later. This gives back what is not in use. */
void lu_tidy(void) { malloc_trim(0); }

/* Text on its way from Blood to Lua. Valid until the next call on the same thread. */
static _Thread_local struct { const uint8_t *p; size_t n; } mail;
void lu_mail(const uint8_t *p, size_t n) { mail.p = p; mail.n = n; }

/* The blocks in memory, as Lua sees them: where the nodes of each slot are, and the table that finds a slot by position.
   Each thread with a Lua state has its own. Lua reads it directly, so blocks must be shown here before any call that changed them returns to Lua. */
struct page { const uint16_t *ids; const uint8_t *light; const uint8_t *param2; };
static _Thread_local struct { struct page *pages; const uint64_t *keys; const uint32_t *slots; uint32_t mask, version; const void *bodies; struct page made; } view;
static _Thread_local size_t page_count;
int32_t lu_show_block(uint32_t slot, const uint16_t *ids, size_t n1, const uint8_t *light, size_t n2, const uint8_t *param2, size_t n3) {
	if (n1 != 4096 || n2 != 4096 || n3 != 4096) return 0;
	if (slot >= page_count) {
		size_t wanted = page_count ? page_count * 2 : 1024;
		while (slot >= wanted) wanted *= 2;
		struct page *p = realloc(view.pages, wanted * sizeof *p);
		if (!p) return 0;
		view.pages = p;
		page_count = wanted;
	}
	view.pages[slot] = (struct page){ ids, light, param2 };
	return 1;
}
void lu_show_table(const uint64_t *keys, size_t n, const uint32_t *slots, size_t n2, uint32_t version) {
	view.keys = keys;
	view.slots = slots;
	view.mask = (uint32_t)(n < n2 ? n : n2) - 1;
	view.version = version;
}

/* The chunk that mods are being told about. */
void lu_show_made(const uint16_t *ids, size_t n1, const uint8_t *light, size_t n2, const uint8_t *param2, size_t n3) {
	view.made = n1 == n2 && n2 == n3 ? (struct page){ ids, light, param2 } : (struct page){ 0 };
}

/* The objects, in the layout of the struct Body in bodies.blood. */
void lu_show_bodies(const void *list, size_t n) { (void)n; view.bodies = list; }

static char dispatch_key;

static int traceback(lua_State *L) {
	if (!lua_isstring(L, 1)) return 1;
	luaL_traceback(L, L, lua_tostring(L, 1), 1);
	return 1;
}

static int set_dispatch(lua_State *L) {
	luaL_checktype(L, 1, LUA_TFUNCTION);
	lua_pushlightuserdata(L, &dispatch_key);
	lua_pushvalue(L, 1);
	lua_rawset(L, LUA_REGISTRYINDEX);
	return 0;
}

/* Opens a state whose globals hold `bridge`: the engine handle, the mailbox, and every Blood function with its type. */
lua_State *lu_open(uint64_t engine) {
	lua_State *L = luaL_newstate();
	if (!L) return NULL;
	luaL_openlibs(L);
	setup_lstrpack(L);
	lua_settop(L, 0);
	lua_newtable(L);
	lua_pushlstring(L, (const char *)&engine, sizeof engine);
	lua_setfield(L, -2, "engine");
	lua_pushlightuserdata(L, &mail);
	lua_setfield(L, -2, "mail");
	lua_pushlightuserdata(L, &view);
	lua_setfield(L, -2, "view");
	lua_pushcfunction(L, set_dispatch);
	lua_setfield(L, -2, "set_dispatch");
	lua_newtable(L);
#define BL(ret, name, args) lua_createtable(L, 2, 0); lua_pushlightuserdata(L, (void *)name); lua_rawseti(L, -2, 1); \
	lua_pushliteral(L, #ret " (*)" #args); lua_rawseti(L, -2, 2); lua_setfield(L, -2, #name);
#include "bridge.def"
#undef BL
	lua_setfield(L, -2, "calls");
	lua_setglobal(L, "bridge");
	return L;
}

void lu_close(lua_State *L) {
	lua_close(L);
	free(view.pages);
	view.pages = NULL;
	page_count = 0;
}

/* Leaves the error on top of the stack in the mailbox. It stays valid until the next call into this state. */
static int32_t report(lua_State *L) {
	size_t n = 0;
	const char *s = lua_tolstring(L, -1, &n);
	if (!s) { s = "(error object is not a string)"; n = strlen(s); }
	lu_mail((const uint8_t *)s, n);
	return -1;
}

/* Runs a chunk of source code. Returns 0, or -1 with the error in the mailbox. */
int32_t lu_run(lua_State *L, const uint8_t *source, size_t length, const uint8_t *name, size_t name_length) {
	lua_settop(L, 0);
	lua_pushcfunction(L, traceback);
	lua_pushlstring(L, (const char *)name, name_length);
	if (luaL_loadbufferx(L, (const char *)source, length, lua_tostring(L, 2), "t") || lua_pcall(L, 0, 0, 1)) return report(L);
	return 0;
}

/* Hands an event to the function given to set_dispatch. Returns its number, or -1 with the error in the mailbox. */
int32_t lu_event(lua_State *L, int32_t kind, double a, double b, const uint8_t *text, size_t length) {
	lua_settop(L, 0);
	lua_pushcfunction(L, traceback);
	lua_pushlightuserdata(L, &dispatch_key);
	lua_rawget(L, LUA_REGISTRYINDEX);
	lua_pushinteger(L, kind);
	lua_pushnumber(L, a);
	lua_pushnumber(L, b);
	lua_pushlstring(L, (const char *)text, length);
	if (lua_pcall(L, 4, 1, 1)) return report(L);
	return lua_isnumber(L, -1) ? (int32_t)lua_tointeger(L, -1) : 0;
}

void lu_mail_copy(uint8_t *out, size_t n) { memcpy(out, mail.p, n < mail.n ? n : mail.n); }
size_t lu_mail_length(void) { return mail.n; }
