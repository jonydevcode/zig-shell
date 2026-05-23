const std = @import("std");
const Args = @import("Args.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const File = std.Io.File;
const Dir = std.Io.Dir;
const ShellState = @import("ShellState.zig");
const platform = @import("platform.zig");

pub fn findExecutableInPath(io: Io, alloc: Allocator, environ_map: *const std.process.Environ.Map, needle: []const u8) ?[]const u8 {
    const env_path = environ_map.get("PATH") orelse return null;
    var it = std.mem.splitScalar(u8, env_path, ':');
    while (it.next()) |part| {
        const home = environ_map.get("HOME") orelse "";
        const final_part = if (std.mem.startsWith(u8, part, "~/"))
            std.fs.path.join(alloc, &.{ home, part[2..] }) catch continue
        else
            alloc.dupe(u8, part) catch continue;
        defer alloc.free(final_part);

        const dir = std.Io.Dir.openDirAbsolute(io, final_part, .{ .iterate = true }) catch continue;
        defer dir.close(io);

        var file_it = dir.iterateAssumeFirstIteration();
        while (file_it.next(io) catch null) |entry| {
            if (entry.kind != .file) continue;

            var file = dir.openFile(io, entry.name, .{}) catch continue;
            defer file.close(io);

            if (platform.isFileExecutable(file) and std.mem.eql(u8, entry.name, needle)) {
                return std.fs.path.join(alloc, &.{ final_part, "/", entry.name }) catch return null;
            }
        }
    }
    return null;
}

pub fn execute(state: *ShellState, input: []const u8) !void {
    // 1. determine the command
    // 2. check if it's an exe
    // 3a. if yes, then split the args and run the exe with the args
    // 3b. if no, then spit out `command not found`
    var args = try Args.init(state.allocator, input);
    defer args.deinit();

    if (args.len <= 0) return;

    if (findExecutableInPath(state.io, state.allocator, state.environ_map, args.argv[0])) |exe_path| {
        defer state.allocator.free(exe_path);
        const result = try std.process.run(state.allocator, state.io, .{ .argv = args.argv, .cwd = .{ .dir = state.cwd } });
        defer state.allocator.free(result.stderr);
        defer state.allocator.free(result.stdout);

        try state.stdout.interface.print("{s}", .{result.stdout});
        try state.stderr.interface.print("{s}", .{result.stderr});
    } else {
        try state.stdout.interface.print("{s}: command not found\n", .{input});
    }
}
