const std = @import("std");
const File = std.Io.File;

pub fn isFileExecutable(file: File) bool {
    var stat: std.c.Stat = undefined;
    if (std.c.fstat(file.handle, &stat) != 0) return false;
    return stat.mode & 0o111 != 0;
}
