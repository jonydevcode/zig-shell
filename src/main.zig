const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const File = std.Io.File;
const Dir = std.Io.Dir;
const assert = std.debug.assert;

const builtin_commands = [_][]const u8{ "echo", "exit", "type", "pwd" };

const ShellState = struct {
    allocator: Allocator,
    environ_map: *const std.process.Environ.Map,
    cwd: Dir,
    stdout: Io.File.Writer,
    stderr: Io.File.Writer,
    io: Io,
};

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

fn isBuiltIn(arg: []const u8) bool {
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

const TokenIterator = struct {
    input: []const u8,
    index: usize = 0,

    pub fn init(input: []const u8) TokenIterator {
        return TokenIterator{ .input = input, .index = 0 };
    }

    pub fn next(self: *TokenIterator, buf: []u8) ?[]const u8 {
        // move through all whitespace
        while (self.index < self.input.len and std.ascii.isWhitespace(self.input[self.index])) {
            self.index += 1;
        }

        // at this point, we're either at self.input.len, ', "", or other char
        if (self.index >= self.input.len) return null;

        var in_single_quotes = false;
        var buf_pos: usize = 0;

        while (self.index < self.input.len) {
            const c = self.input[self.index];

            if (in_single_quotes) {
                // keep copying to buf and advancing until I see the closing single quote
                if (c == '\'') {
                    in_single_quotes = false;
                } else {
                    buf[buf_pos] = c;
                    buf_pos += 1;
                }
                self.index += 1;
                continue;
            }

            if (std.ascii.isWhitespace(c)) {
                // return the captured block
                return buf[0..buf_pos];
            }

            if (c == '\'') {
                in_single_quotes = true;
                self.index += 1;
                continue;
            }

            // here means: not inside '', not whitespace, not a '
            buf[buf_pos] = c;
            buf_pos += 1;
            self.index += 1;
        }

        // user didn't provide closing '
        if (in_single_quotes) return null;

        return buf[0..buf_pos];
    }

    // pub fn slices(self: *TokenIterator, slicebuf: [][]u8) [][]const u8 {
    //     var slicebufpos: usize = 0;
    //     while (self.next(slicebuf[slicebufpos])) {
    //         slicebufpos += 1;
    //     }
    //     return slicebuf[0..slicebufpos];
    // }
};

////////////////////////////////////////////////////////////////////////////////
/// HANDLERS
////////////////////////////////////////////////////////////////////////////////

fn handlePwd(state: *ShellState) !void {
    var tmpbuf: [Dir.max_path_bytes]u8 = undefined;
    const cwd_path_len = try state.cwd.realPathFile(state.io, ".", &tmpbuf);
    try state.stdout.interface.print("{s}\n", .{tmpbuf[0..cwd_path_len]});
}

fn handleCd(state: *ShellState, arg: []const u8) !void {
    if (getCdDir(state.io, state.environ_map, state.cwd, arg)) |new_cwd| {
        state.cwd = new_cwd;
    } else {
        try state.stdout.interface.print("cd: {s}: No such file or directory\n", .{arg});
    }
}

fn handleType(state: *ShellState, arg: []const u8) !void {
    if (isBuiltIn(arg)) {
        try state.stdout.interface.print("{s} is a shell builtin\n", .{arg});
    } else {
        if (findExecutableInPATH(state.io, state.allocator, state.environ_map, arg)) |exe_path| {
            defer state.allocator.free(exe_path);
            try state.stdout.interface.print("{s} is {s}\n", .{ arg, exe_path });
        } else {
            try state.stdout.interface.print("{s}: not found\n", .{arg});
        }
    }
}

fn handleRun(state: *ShellState, input: []const u8) !bool {
    // 1. determine the command
    // 2. check if it's an exe
    // 3a. if yes, then split the args and run the exe with the args
    // 3b. if no, then spit out `command not found`
    const allocator = state.allocator;
    var args_buf: [256][]const u8 = undefined;
    var argc: usize = 0;

    var it = TokenIterator.init(input);
    var buf: [4096]u8 = undefined;
    while (it.next(&buf)) |part| {
        if (argc >= args_buf.len) return error.TooManyArguments;
        args_buf[argc] = try allocator.dupe(u8, part);
        argc += 1;
    }
    defer {
        for (args_buf[0..argc]) |arg| {
            allocator.free(arg);
        }
    }

    const argv = args_buf[0..argc];

    if (findExecutableInPATH(state.io, allocator, state.environ_map, argv[0])) |exe_path| {
        defer allocator.free(exe_path);
        const result = try std.process.run(allocator, state.io, .{ .argv = argv, .cwd = .{ .dir = state.cwd } });
        defer allocator.free(result.stderr);
        defer allocator.free(result.stdout);

        try state.stdout.interface.print("{s}", .{result.stdout});
        try state.stderr.interface.print("{s}", .{result.stderr});
        return true;
    } else {
        return false;
    }
    unreachable;
}

pub fn main(init: std.process.Init) !void {
    var stdout = std.Io.File.stdout().writer(init.io, &.{});
    const stderr = std.Io.File.stderr().writer(init.io, &.{});

    // allocator
    var debug_allocator = std.heap.DebugAllocator(.{}).init;
    defer std.debug.assert(debug_allocator.deinit() == .ok);
    const allocator = debug_allocator.allocator();

    // state to be passed to each handler
    var state = ShellState{
        .allocator = allocator,
        .cwd = Dir.cwd(),
        .stderr = stderr,
        .stdout = stdout,
        .io = init.io,
        .environ_map = init.environ_map,
    };

    while (true) {
        try stdout.interface.print("$ ", .{});

        var stdin_buffer: [4096]u8 = undefined;
        var stdin = std.Io.File.stdin().readerStreaming(init.io, &stdin_buffer);

        if (try stdin.interface.takeDelimiter('\n')) |input| {
            if (std.mem.eql(u8, input, "exit")) {
                return;
            } else if (std.mem.eql(u8, input, "pwd")) {
                try handlePwd(&state);
            } else if (std.mem.startsWith(u8, input, "cd ")) {
                // const arg = input[3..];
                var it = TokenIterator.init(input[3..]);
                var buf: [4096]u8 = undefined;
                if (it.next(&buf)) |arg| {
                    try handleCd(&state, arg);
                }
            } else if (std.mem.startsWith(u8, input, "echo ")) {
                var it = TokenIterator.init(input[5..]);
                var buf: [4096]u8 = undefined;
                var argc: usize = 0;
                while (it.next(&buf)) |arg| {
                    if (argc > 0) try stdout.interface.print(" ", .{});
                    try stdout.interface.print("{s}", .{arg});
                    argc += 1;
                }
                try stdout.interface.print("\n", .{});
                // try stdout.interface.print("{s}\n", .{input[5..]});
            } else if (std.mem.startsWith(u8, input, "type ")) {
                const arg = input[5..];
                try handleType(&state, arg);
            } else {
                if (!try handleRun(&state, input)) {
                    try stdout.interface.print("{s}: command not found\n", .{input});
                }
            }
        }
    }
}
