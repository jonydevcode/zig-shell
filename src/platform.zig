const builtin = @import("builtin");

const os = builtin.target.os;

const impl = if (os.tag.isDarwin())
    @import("platform/macos.zig")
else if (os.tag == .linux)
    @import("platform/linux.zig")
else
    @compileError("unsupported OS: " ++ @tagName(os.tag));

pub const isFileExecutable = impl.isFileExecutable;
