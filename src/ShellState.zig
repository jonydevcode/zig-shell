const ShellState = @This();
const std = @import("std");

allocator: std.mem.Allocator,
environ_map: *const std.process.Environ.Map,
cwd: std.Io.Dir,
stdout: std.Io.File.Writer,
stderr: std.Io.File.Writer,
io: std.Io,
