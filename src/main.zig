const std = @import("std");

// const Command = enum {
//     exit,
// };

// fn parseCommand(command: []const u8) ?Command {
//     return std.meta.stringToEnum(Command, command);
// }

pub fn main(init: std.process.Init) !void {
    var stdout = std.Io.File.stdout().writer(init.io, &.{});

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
            } else {
                std.debug.print("{s}: command not found\n", .{input});
            }
            // const command = parseCommand(input) orelse {
            //     std.debug.print("{s}: command not found\n", .{input});
            //     continue;
            // };
            // switch (command) {
            //     .exit => return,
            // }
        }
    }
}
