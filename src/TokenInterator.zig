const TokenIterator = @This();

const std = @import("std");

input: []const u8,
index: usize = 0,

const ParserState = enum {
    normal,
    single_quotes,
    double_quotes,
};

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

    var state = ParserState.normal;
    var buf_pos: usize = 0;
    var token_started = false; // true, once it encounters anything that begins or continues a token

    while (self.index < self.input.len) {
        const c = self.input[self.index];
        const next_c = if (self.index + 1 < self.input.len) self.input[self.index + 1] else null;

        switch (state) {
            .normal => {
                if (c == '\\') {
                    token_started = true;
                    // assume we don't have to deal with these cases yet:
                    // next_c is {EOF, \n}
                    buf[buf_pos] = next_c orelse return null;
                    buf_pos += 1;
                    self.index += 2;
                } else if (c == '\'') {
                    state = ParserState.single_quotes;
                    self.index += 1;
                    continue;
                } else if (c == '"') {
                    state = ParserState.double_quotes;
                    self.index += 1;
                    continue;
                } else if (std.ascii.isWhitespace(c)) {
                    // return the captured block
                    return buf[0..buf_pos];
                } else {
                    // here means: not inside '' or "", not whitespace, not a ' or "
                    buf[buf_pos] = c;
                    buf_pos += 1;
                    self.index += 1;
                }
            },
            .single_quotes => {
                // keep copying to buf and advancing until I see the closing single quote
                if (c == '\'') {
                    // found the end
                    state = ParserState.normal;
                } else {
                    buf[buf_pos] = c;
                    buf_pos += 1;
                }
                self.index += 1;
            },
            .double_quotes => {
                if (c == '"') {
                    // found the end
                    state = ParserState.normal;
                } else if (c == '\\') {
                    token_started = true;
                    // assume we don't have to deal with these cases yet:
                    // next_c is {EOF, \n}
                    buf[buf_pos] = next_c orelse return null;
                    buf_pos += 1;
                    self.index += 2;
                    continue;
                } else {
                    buf[buf_pos] = c;
                    buf_pos += 1;
                }
                self.index += 1;
            },
        }
    }

    // user didn't provide closing '
    if (state != .normal) return null;

    return buf[0..buf_pos];
}
