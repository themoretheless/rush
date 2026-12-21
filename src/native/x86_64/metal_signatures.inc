// Metal can only run in the owning execution. Dispatch has six public
// arguments plus a hidden arena end on the Darwin stack.
#define MTL(name,entry,out,n,a,b,c,d,e) BUILTIN(io_mtl_ ## name,entry,IO_METAL,out,n,a,b,c,d,e)
    MTL(open,     LmtOpen,     I,0,0,0,0,0,0)
    MTL(close,    LmtClose,    I,1,I,0,0,0,0)
    MTL(name,     LmtName,     S,1,I,0,0,0,0)
    MTL(info,     LmtInfo,     I,2,I,I,0,0,0)
    MTL(compile,  LmtCompile,  I,3,I,S,S,0,0)
    MTL(buffer,   LmtBuffer,   I,2,I,I,0,0,0)
    MTL(view_i64, LmtView64,   TY_I64_BUF,1,I,0,0,0,0)
    MTL(view_f64, LmtView64,   TY_F64_BUF,1,I,0,0,0,0)
    MTL(view_u8,  LmtView8,    TY_U8_BUF,1,I,0,0,0,0)
    MTL(upload,   LmtUpload,   I,5,I,I,R,I,I)
    MTL(read,     LmtRead,     I,5,I,I,W,I,I)
    MTL(wait,     LmtWait,     I,1,I,0,0,0,0)
    MTL(error,    LmtError,    S,0,0,0,0,0,0)
    BUILTIN6(io_mtl_run,            LmtRun,  IO_METAL,I,6,I,(TY_I64_BUF|IO_READ_ONLY),I,I,I,I)
    BUILTIN6(io_mtl_dispatch_async, LmtAsync,IO_METAL,I,6,I,(TY_I64_BUF|IO_READ_ONLY),I,I,I,I)
#undef MTL
