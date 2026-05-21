const std = @import("std");
const builtin = @import("builtin");

// const Command = enum {
//     exit,
// };

// fn parseCommand(command: []const u8) ?Command {
//     return std.meta.stringToEnum(Command, command);
// }

const builtins = [_][]const u8{ "echo", "exit", "type" };

fn isExecutableLinux(file: std.Io.File) bool {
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
}

fn find_exe_in_path(io: std.Io, allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map, needle: []const u8) ?[]u8 {
    const env_path = environ_map.get("PATH") orelse return null;
    var it = std.mem.splitScalar(u8, env_path, ':');
    while (it.next()) |part| {
        // std.debug.print("DIRECTORY: {s}\n", .{part});
        const home = environ_map.get("HOME") orelse "";

        const final_part = if (std.mem.startsWith(u8, part, "~/"))
            std.fs.path.join(allocator, &.{ home, part[2..] }) catch continue
        else
            allocator.dupe(u8, part) catch continue;
        defer allocator.free(final_part);

        const dir = std.Io.Dir.openDirAbsolute(io, final_part, .{ .iterate = true }) catch continue;
        defer dir.close(io);

        var file_it = dir.iterateAssumeFirstIteration();
        while (file_it.next(io) catch null) |entry| {
            if (entry.kind != .file) continue;
            // std.debug.print("checking: {s}\n", .{entry.name});

            var file = dir.openFile(io, entry.name, .{}) catch continue;
            defer file.close(io);
            var stat: std.c.Stat = undefined;

            switch (builtin.os.tag) {
                .macos => {
                    if (std.c.fstat(file.handle, &stat) != 0) continue;
                    if (stat.mode & 0o111 != 0) {
                        // std.debug.print("FILE EXEC: {s}\n", .{entry.name});
                        if (std.mem.eql(u8, entry.name, needle)) {
                            return std.fs.path.join(allocator, &.{ final_part, "/", entry.name }) catch return null;
                        }
                    }
                },
                .linux => {
                    if (isExecutableLinux(file)) {
                        if (std.mem.eql(u8, entry.name, needle)) {
                            return std.fs.path.join(allocator, &.{ final_part, "/", entry.name }) catch return null;
                        }
                    }
                },
                else => continue,
            }
        }
    }
    return null;
}

pub fn main(init: std.process.Init) !void {
    var stdout = std.Io.File.stdout().writer(init.io, &.{});

    // allocator
    var debug_allocator = std.heap.DebugAllocator(.{}).init;
    defer std.debug.assert(debug_allocator.deinit() == .ok);
    const allocator = debug_allocator.allocator();

    while (true) {
        try stdout.interface.print("$ ", .{});

        var stdin_buffer: [4096]u8 = undefined;
        var stdin = std.Io.File.stdin().readerStreaming(init.io, &stdin_buffer);

        const maybe_input = try stdin.interface.takeDelimiter('\n');

        if (maybe_input) |input| {
            if (std.mem.eql(u8, input, "exit")) {
                return;
            } else if (std.mem.startsWith(u8, input, "echo ")) {
                try stdout.interface.print("{s}\n", .{input[5..]});
            } else if (std.mem.startsWith(u8, input, "type ")) {
                const arg = input[5..];
                var found_builtin = false;
                for (builtins) |cmd| {
                    if (std.mem.eql(u8, arg, cmd)) {
                        try stdout.interface.print("{s} is a shell builtin\n", .{arg});
                        found_builtin = true;
                        break;
                    }
                }
                if (!found_builtin) {
                    const maybe_exe_path = find_exe_in_path(init.io, allocator, init.environ_map, arg);
                    if (maybe_exe_path) |exe_path| {
                        defer allocator.free(exe_path);
                        try stdout.interface.print("{s} is {s}\n", .{ arg, exe_path });
                    } else {
                        try stdout.interface.print("{s}: not found\n", .{arg});
                    }
                }
            } else {
                std.debug.print("{s}: command not found\n", .{input});
            }
        }
    }
}
