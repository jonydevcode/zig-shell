const TokenIterator = @This();

const std = @import("std");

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
    var in_double_quotes = false;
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

        if (in_double_quotes) {
            if (c == '"') {
                in_double_quotes = false;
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

        if (c == '"') {
            in_double_quotes = true;
            self.index += 1;
            continue;
        }

        // here means: not inside '' or "", not whitespace, not a ' or "
        buf[buf_pos] = c;
        buf_pos += 1;
        self.index += 1;
    }

    // user didn't provide closing '
    if (in_single_quotes) return null;

    return buf[0..buf_pos];
}
