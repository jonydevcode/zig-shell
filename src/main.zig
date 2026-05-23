const std = @import("std");
const builtin = @import("builtin");
const TokenIterator = @import("TokenInterator.zig");
const platform = @import("platform.zig");
const Args = @import("Args.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const File = std.Io.File;
const Dir = std.Io.Dir;
const ShellState = @import("ShellState.zig");
const builtins = @import("builtins.zig");
const command = @import("command.zig");
const assert = std.debug.assert;

pub fn main(init: std.process.Init) !void {
    var stdout = std.Io.File.stdout().writer(init.io, &.{});
    const stderr = std.Io.File.stderr().writer(init.io, &.{});

    var state = ShellState{
        .allocator = init.gpa,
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
                try builtins.handlePwd(&state);
            } else if (std.mem.startsWith(u8, input, "cd ")) {
                try builtins.handleCd(&state, input);
            } else if (std.mem.startsWith(u8, input, "echo ")) {
                try builtins.handleEcho(&state, input);
            } else if (std.mem.startsWith(u8, input, "type ")) {
                // const arg = input[5..];
                try builtins.handleType(&state, input);
            } else {
                if (!try command.execute(&state, input)) {
                    try stdout.interface.print("{s}: command not found\n", .{input});
                }
            }
        }
    }
}
