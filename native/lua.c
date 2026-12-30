/* The thin layer between Blood and LuaJIT: opening a Lua state, running files in it, handing over function addresses. */
#include <stdint.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "lstrpack.h"

#define BL(ret, name, args) extern ret name args;
#include "bridge.def"
#undef BL

/* Text on its way from Blood to Lua. Valid until the next call on the same thread. */
static _Thread_local struct { const uint8_t *p; size_t n; } mail;
void lu_mail(const uint8_t *p, size_t n) { mail.p = p; mail.n = n; }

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

void lu_close(lua_State *L) { lua_close(L); }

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
