-- A class that all Lua states know, so its objects can travel between them.
core.register_portable_metatable("probe:fancy", { __index = { hello = function(self) return "hello " .. self.name end } })
