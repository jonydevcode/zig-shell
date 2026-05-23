const std = @import("std");
const Args = @import("Args.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const File = std.Io.File;
const Dir = std.Io.Dir;
const ShellState = @import("ShellState.zig");
const platform = @import("platform.zig");
const command = @import("command.zig");

const builtin_commands = [_][]const u8{ "echo", "exit", "type", "pwd" };

pub fn isBuiltIn(arg: []const u8) bool {
    for (builtin_commands) |cmd| {
        if (std.mem.eql(u8, arg, cmd)) {
            return true;
        }
    }
    return false;
}

/// Returns the new cwd if successful. null otherwise.
fn getCdDir(io: Io, environ_map: *const std.process.Environ.Map, cwd: Dir, arg: []const u8) ?Dir {
    if (std.mem.startsWith(u8, arg, "/")) {
        // absolute path
        return std.Io.Dir.openDirAbsolute(io, arg, .{}) catch null;
    } else if (std.mem.eql(u8, arg, "~")) {
        const home = environ_map.get("HOME") orelse "";
        return std.Io.Dir.openDirAbsolute(io, home, .{}) catch null;
    } else if (std.mem.startsWith(u8, arg, "~/")) {
        const home = environ_map.get("HOME") orelse "";
        // replace the ~ with $HOME without allocation
        var tmpbuf: [Dir.max_path_bytes]u8 = undefined;
        @memcpy(tmpbuf[0..home.len], home);
        tmpbuf[home.len] = '/';
        @memcpy(tmpbuf[home.len + 1 ..][0..arg.len], arg);
        const new_len = home.len + 1 + arg.len;
        return std.Io.Dir.openDirAbsolute(io, tmpbuf[0..new_len], .{}) catch null;
    } else {
        return cwd.openDir(io, arg, .{}) catch null;
    }
}

pub fn handlePwd(state: *ShellState) !void {
    var tmpbuf: [Dir.max_path_bytes]u8 = undefined;
    const cwd_path_len = try state.cwd.realPathFile(state.io, ".", &tmpbuf);
    try state.stdout.interface.print("{s}\n", .{tmpbuf[0..cwd_path_len]});
}

pub fn handleCd(state: *ShellState, input: []const u8) !void {
    var args = try Args.init(state.allocator, input);
    defer args.deinit();

    if (args.len <= 1) return;

    if (getCdDir(state.io, state.environ_map, state.cwd, args.argv[1])) |new_cwd| {
        state.cwd = new_cwd;
    } else {
        try state.stdout.interface.print("cd: {s}: No such file or directory\n", .{args.argv[1]});
    }
}

pub fn handleEcho(state: *ShellState, input: []const u8) !void {
    var args = try Args.init(state.allocator, input);
    defer args.deinit();
    for (1..args.len) |i| { // index 0 is for the echo command
        if (i >= 2) try state.stdout.interface.print(" ", .{});
        try state.stdout.interface.print("{s}", .{args.argv[i]});
    }
    try state.stdout.interface.print("\n", .{});
}

pub fn handleType(state: *ShellState, input: []const u8) !void {
    var args = try Args.init(state.allocator, input);
    defer args.deinit();

    if (args.len <= 1) return;

    const arg = args.argv[1];

    if (isBuiltIn(arg)) {
        try state.stdout.interface.print("{s} is a shell builtin\n", .{arg});
    } else {
        if (command.findExecutableInPath(state.io, state.allocator, state.environ_map, arg)) |exe_path| {
            defer state.allocator.free(exe_path);
            try state.stdout.interface.print("{s} is {s}\n", .{ arg, exe_path });
        } else {
            try state.stdout.interface.print("{s}: not found\n", .{arg});
        }
    }
}
