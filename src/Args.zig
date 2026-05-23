const Args = @This();
const std = @import("std");
const TokenIterator = @import("TokenInterator.zig");

const Allocator = std.mem.Allocator;

pub const max_command_line_bytes = 4096;

len: usize = 0,
argv: [][]const u8,
allocator: Allocator,

pub fn init(allocator: Allocator, input: []const u8) !Args {
    var args_list = std.ArrayList([]const u8).empty;
    defer args_list.deinit(allocator);
    errdefer {
        for (args_list.items) |arg| {
            allocator.free(arg);
        }
    }
    var it = TokenIterator.init(input);
    var buf: [max_command_line_bytes]u8 = undefined;
    while (it.next(&buf)) |part| {
        // this block exists to limit the lifetime of the free() call
        // to each iteration, not the entire for loop duration
        {
            // TODO: Implement the escaping here
            const s = try allocator.dupe(u8, part);
            errdefer allocator.free(s);

            try args_list.append(allocator, s);
        }
    }
    return Args{ .allocator = allocator, .len = args_list.items.len, .argv = try args_list.toOwnedSlice(allocator) };
}

pub fn deinit(self: *Args) void {
    for (0..self.len) |i| {
        self.allocator.free(self.argv[i]);
    }
    self.allocator.free(self.argv);
    self.* = undefined;
}
