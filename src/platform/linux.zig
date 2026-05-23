const std = @import("std");
const File = std.Io.File;

pub fn isFileExecutable(file: File) bool {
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
