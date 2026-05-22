const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const File = std.Io.File;
const Dir = std.Io.Dir;
const assert = std.debug.assert;

const builtin_commands = [_][]const u8{ "echo", "exit", "type", "pwd" };

fn isExecutable(file: File) bool {
    if (builtin.target.os.tag.isDarwin()) {
        var stat: std.c.Stat = undefined;
        if (std.c.fstat(file.handle, &stat) != 0) return false;
        return stat.mode & 0o111 != 0;
    } else if (builtin.target.os.tag == .linux) {
        const linux = std.os.linux;

        var statx: linux.Statx = undefined;
        const rc = linux.statx(
            file.handle,
            "",
            linux.AT.EMPTY_PATH,
            .{ .MODE = true },
            &statx,
        );

        if (linux.errno(rc) != .SUCCESS) return false;

        return statx.mode & 0o111 != 0;
    } else {
        @compileError("OS unsupported");
    }
    unreachable;
}

fn findExecutableInPATH(io: Io, alloc: Allocator, environ_map: *const std.process.Environ.Map, needle: []const u8) ?[]const u8 {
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

            if (isExecutable(file) and std.mem.eql(u8, entry.name, needle)) {
                return std.fs.path.join(alloc, &.{ final_part, "/", entry.name }) catch return null;
            }
        }
    }
    return null;
}

/// Returns the new cwd if successful. null otherwise.
fn handleCd(io: Io, arg: []u8, cwd: Dir, environ_map: *const std.process.Environ.Map) ?Dir {
    if (std.mem.startsWith(u8, arg, "/")) {
        // absolute path
        return std.Io.Dir.openDirAbsolute(io, arg, .{}) catch null;
    } else if (std.mem.eql(u8, arg, "~")) {
        const home = environ_map.get("HOME") orelse "";
        return std.Io.Dir.openDirAbsolute(io, home, .{}) catch null;
    } else if (std.mem.startsWith(u8, arg, "~/")) {
        const home = environ_map.get("HOME") orelse "";
        var tmpbuf: [Dir.max_path_bytes]u8 = undefined;
        @memcpy(tmpbuf[0..home.len], home);
        tmpbuf[home.len] = '/';
        @memcpy(tmpbuf[home.len + 1 ..][0..arg.len], arg);
        const new_len = home.len + 1 + arg.len;
        return std.Io.Dir.openDirAbsolute(io, tmpbuf[0..new_len], .{}) catch null;
    } else {
        return cwd.openDir(io, arg, .{}) catch null;
    }
    unreachable;
}

fn isBuiltIn(arg: []u8) bool {
    for (builtin_commands) |cmd| {
        if (std.mem.eql(u8, arg, cmd)) {
            return true;
        }
    }
    return false;
}

pub fn main(init: std.process.Init) !void {
    var stdout = std.Io.File.stdout().writer(init.io, &.{});
    var stderr = std.Io.File.stderr().writer(init.io, &.{});

    // allocator
    var debug_allocator = std.heap.DebugAllocator(.{}).init;
    defer std.debug.assert(debug_allocator.deinit() == .ok);
    const allocator = debug_allocator.allocator();

    // cwd
    var cwd = Dir.cwd();

    while (true) {
        try stdout.interface.print("$ ", .{});

        var stdin_buffer: [4096]u8 = undefined;
        var stdin = std.Io.File.stdin().readerStreaming(init.io, &stdin_buffer);

        if (try stdin.interface.takeDelimiter('\n')) |input| {
            if (std.mem.eql(u8, input, "exit")) {
                return;
            } else if (std.mem.eql(u8, input, "pwd")) {
                var tmpbuf: [std.Io.Dir.max_path_bytes]u8 = undefined;
                const cwd_path_len = try cwd.realPathFile(init.io, ".", &tmpbuf);
                try stdout.interface.print("{s}\n", .{tmpbuf[0..cwd_path_len]});
            } else if (std.mem.startsWith(u8, input, "cd ")) {
                const arg = input[3..];
                if (handleCd(init.io, arg, cwd, init.environ_map)) |new_cwd| {
                    cwd = new_cwd;
                } else {
                    try stdout.interface.print("cd: {s}: No such file or directory\n", .{arg});
                }
            } else if (std.mem.startsWith(u8, input, "echo ")) {
                try stdout.interface.print("{s}\n", .{input[5..]});
            } else if (std.mem.startsWith(u8, input, "type ")) {
                const arg = input[5..];
                if (isBuiltIn(arg)) {
                    try stdout.interface.print("{s} is a shell builtin\n", .{arg});
                } else {
                    if (findExecutableInPATH(init.io, allocator, init.environ_map, arg)) |exe_path| {
                        defer allocator.free(exe_path);
                        try stdout.interface.print("{s} is {s}\n", .{ arg, exe_path });
                    } else {
                        try stdout.interface.print("{s}: not found\n", .{arg});
                    }
                }
            } else {
                // 1. determine the command
                // 2. check if it's an exe
                // 3a. if yes, then split the args and run the exe with the args
                // 3b. if no, then spit out `command not found`
                var args_buf: [256][]const u8 = undefined;
                var argc: usize = 0;

                var it = std.mem.splitScalar(u8, input, ' ');
                while (it.next()) |part| {
                    if (part.len == 0) continue;
                    if (argc >= args_buf.len) return error.TooManyArguments;
                    args_buf[argc] = part;
                    argc += 1;
                }

                const argv = args_buf[0..argc];

                if (findExecutableInPATH(init.io, allocator, init.environ_map, argv[0])) |exe_path| {
                    defer allocator.free(exe_path);
                    const result = try std.process.run(allocator, init.io, .{ .argv = argv, .cwd = .{ .dir = cwd } });
                    defer allocator.free(result.stderr);
                    defer allocator.free(result.stdout);

                    try stdout.interface.print("{s}", .{result.stdout});
                    try stderr.interface.print("{s}", .{result.stderr});
                } else {
                    try stdout.interface.print("{s}: command not found\n", .{input});
                }
            }
        }
    }
}
