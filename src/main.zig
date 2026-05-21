const std = @import("std");

pub fn main(init: std.process.Init) !void {
    var stdout = std.Io.File.stdout().writer(init.io, &.{});

    while (true) {
        try stdout.interface.print("$ ", .{});

        var stdin_buffer: [4096]u8 = undefined;
        var stdin = std.Io.File.stdin().readerStreaming(init.io, &stdin_buffer);

        const maybe_command = try stdin.interface.takeDelimiter('\n');

        if (maybe_command) |command| {
            std.debug.print("{s}: command not found\n", .{command});
        }
    }
}
