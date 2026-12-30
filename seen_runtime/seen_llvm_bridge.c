// seen_llvm_bridge.c — Optional in-process libLLVM C API backend bridge.
// Dynamically loads libLLVM.so via dlopen (zero hard link-time dependency,
// portable across Linux distros, macOS, and Windows). Falls back cleanly to
// subprocess opt/llc when libLLVM.so is unavailable.

#if defined(__linux__) && !defined(__EMSCRIPTEN__)
#include <dlfcn.h>

typedef void *SeenLLVMContextRef;
typedef void *SeenLLVMModuleRef;
typedef void *SeenLLVMMemoryBufferRef;
typedef void *SeenLLVMTargetRef;
typedef void *SeenLLVMTargetMachineRef;
typedef void *SeenLLVMPassBuilderOptionsRef;
typedef void *SeenLLVMErrorRef;

typedef int (*seen_llvm_bool_fn)(void);
typedef void (*seen_llvm_void_fn)(void);
typedef SeenLLVMContextRef (*seen_llvm_ctx_create_fn)(void);
typedef void (*seen_llvm_ctx_dispose_fn)(SeenLLVMContextRef);
typedef int (*seen_llvm_buf_file_fn)(const char *, SeenLLVMMemoryBufferRef *, char **);
typedef int (*seen_llvm_parse_ir_fn)(SeenLLVMContextRef, SeenLLVMMemoryBufferRef, SeenLLVMModuleRef *, char **);
typedef void (*seen_llvm_dispose_mod_fn)(SeenLLVMModuleRef);
typedef void (*seen_llvm_dispose_msg_fn)(char *);
typedef char *(*seen_llvm_get_triple_fn)(void);
typedef int (*seen_llvm_get_target_fn)(const char *, SeenLLVMTargetRef *, char **);
typedef SeenLLVMTargetMachineRef (*seen_llvm_create_tm_fn)(
    SeenLLVMTargetRef, const char *, const char *, const char *, int, int, int);
typedef void (*seen_llvm_dispose_tm_fn)(SeenLLVMTargetMachineRef);
typedef SeenLLVMPassBuilderOptionsRef (*seen_llvm_create_pbo_fn)(void);
typedef void (*seen_llvm_dispose_pbo_fn)(SeenLLVMPassBuilderOptionsRef);
typedef SeenLLVMErrorRef (*seen_llvm_run_passes_fn)(
    SeenLLVMModuleRef, const char *, SeenLLVMTargetMachineRef, SeenLLVMPassBuilderOptionsRef);
typedef void (*seen_llvm_consume_err_fn)(SeenLLVMErrorRef);
typedef int (*seen_llvm_emit_file_fn)(
    SeenLLVMTargetMachineRef, SeenLLVMModuleRef, const char *, int, char **);
typedef void (*seen_llvm_set_triple_fn)(SeenLLVMModuleRef, const char *);
typedef const char *(*seen_llvm_get_mod_triple_fn)(SeenLLVMModuleRef);

typedef struct {
    int initialized;
    int available;
    void *handle;
    seen_llvm_ctx_create_fn ctx_create;
    seen_llvm_ctx_dispose_fn ctx_dispose;
    seen_llvm_buf_file_fn buf_file;
    seen_llvm_parse_ir_fn parse_ir;
    seen_llvm_dispose_mod_fn dispose_mod;
    seen_llvm_dispose_msg_fn dispose_msg;
    seen_llvm_get_triple_fn get_triple;
    seen_llvm_get_target_fn get_target;
    seen_llvm_create_tm_fn create_tm;
    seen_llvm_dispose_tm_fn dispose_tm;
    seen_llvm_create_pbo_fn create_pbo;
    seen_llvm_dispose_pbo_fn dispose_pbo;
    seen_llvm_run_passes_fn run_passes;
    seen_llvm_consume_err_fn consume_err;
    seen_llvm_emit_file_fn emit_file;
    seen_llvm_get_mod_triple_fn get_mod_triple;
    void *(*get_named_global)(SeenLLVMModuleRef, const char *);
} SeenLlvmBridge;

static SeenLlvmBridge g_seen_llvm_bridge = {0};

static void seen_llvm_bridge_init_once(void) {
    if (g_seen_llvm_bridge.initialized) return;
    g_seen_llvm_bridge.initialized = 1;

    static const char *candidates[] = {
        "libLLVM.so",
        "libLLVM-23.so",
        "libLLVM-22.so",
        "libLLVM-21.so",
        "libLLVM-20.so",
        NULL
    };
    void *h = NULL;
    for (int i = 0; candidates[i] != NULL; i++) {
        h = dlopen(candidates[i], RTLD_LAZY | RTLD_LOCAL);
        if (h != NULL) break;
    }
    if (h == NULL) return;

    g_seen_llvm_bridge.handle = h;
    g_seen_llvm_bridge.ctx_create = (seen_llvm_ctx_create_fn)dlsym(h, "LLVMContextCreate");
    g_seen_llvm_bridge.ctx_dispose = (seen_llvm_ctx_dispose_fn)dlsym(h, "LLVMContextDispose");
    g_seen_llvm_bridge.buf_file = (seen_llvm_buf_file_fn)dlsym(h, "LLVMCreateMemoryBufferWithContentsOfFile");
    g_seen_llvm_bridge.parse_ir = (seen_llvm_parse_ir_fn)dlsym(h, "LLVMParseIRInContext");
    g_seen_llvm_bridge.dispose_mod = (seen_llvm_dispose_mod_fn)dlsym(h, "LLVMDisposeModule");
    g_seen_llvm_bridge.dispose_msg = (seen_llvm_dispose_msg_fn)dlsym(h, "LLVMDisposeMessage");
    g_seen_llvm_bridge.get_triple = (seen_llvm_get_triple_fn)dlsym(h, "LLVMGetDefaultTargetTriple");
    g_seen_llvm_bridge.get_target = (seen_llvm_get_target_fn)dlsym(h, "LLVMGetTargetFromTriple");
    g_seen_llvm_bridge.create_tm = (seen_llvm_create_tm_fn)dlsym(h, "LLVMCreateTargetMachine");
    g_seen_llvm_bridge.dispose_tm = (seen_llvm_dispose_tm_fn)dlsym(h, "LLVMDisposeTargetMachine");
    g_seen_llvm_bridge.create_pbo = (seen_llvm_create_pbo_fn)dlsym(h, "LLVMCreatePassBuilderOptions");
    g_seen_llvm_bridge.dispose_pbo = (seen_llvm_dispose_pbo_fn)dlsym(h, "LLVMDisposePassBuilderOptions");
    g_seen_llvm_bridge.run_passes = (seen_llvm_run_passes_fn)dlsym(h, "LLVMRunPasses");
    g_seen_llvm_bridge.consume_err = (seen_llvm_consume_err_fn)dlsym(h, "LLVMConsumeError");
    g_seen_llvm_bridge.emit_file = (seen_llvm_emit_file_fn)dlsym(h, "LLVMTargetMachineEmitToFile");
    g_seen_llvm_bridge.get_mod_triple = (seen_llvm_get_mod_triple_fn)dlsym(h, "LLVMGetTarget");
    g_seen_llvm_bridge.get_named_global = (void *(*)(SeenLLVMModuleRef, const char *))dlsym(h, "LLVMGetNamedGlobal");

    if (!g_seen_llvm_bridge.ctx_create || !g_seen_llvm_bridge.ctx_dispose ||
        !g_seen_llvm_bridge.buf_file || !g_seen_llvm_bridge.parse_ir ||
        !g_seen_llvm_bridge.dispose_mod || !g_seen_llvm_bridge.dispose_msg ||
        !g_seen_llvm_bridge.get_triple || !g_seen_llvm_bridge.get_target ||
        !g_seen_llvm_bridge.create_tm || !g_seen_llvm_bridge.dispose_tm ||
        !g_seen_llvm_bridge.create_pbo || !g_seen_llvm_bridge.dispose_pbo ||
        !g_seen_llvm_bridge.run_passes || !g_seen_llvm_bridge.consume_err ||
        !g_seen_llvm_bridge.emit_file) {
        dlclose(h);
        g_seen_llvm_bridge.handle = NULL;
        return;
    }

#if defined(__x86_64__)
    seen_llvm_void_fn init_ti = (seen_llvm_void_fn)dlsym(h, "LLVMInitializeX86TargetInfo");
    seen_llvm_void_fn init_t  = (seen_llvm_void_fn)dlsym(h, "LLVMInitializeX86Target");
    seen_llvm_void_fn init_mc = (seen_llvm_void_fn)dlsym(h, "LLVMInitializeX86TargetMC");
    seen_llvm_void_fn init_ap = (seen_llvm_void_fn)dlsym(h, "LLVMInitializeX86AsmPrinter");
    seen_llvm_void_fn init_as = (seen_llvm_void_fn)dlsym(h, "LLVMInitializeX86AsmParser");
#elif defined(__aarch64__)
    seen_llvm_void_fn init_ti = (seen_llvm_void_fn)dlsym(h, "LLVMInitializeAArch64TargetInfo");
    seen_llvm_void_fn init_t  = (seen_llvm_void_fn)dlsym(h, "LLVMInitializeAArch64Target");
    seen_llvm_void_fn init_mc = (seen_llvm_void_fn)dlsym(h, "LLVMInitializeAArch64TargetMC");
    seen_llvm_void_fn init_ap = (seen_llvm_void_fn)dlsym(h, "LLVMInitializeAArch64AsmPrinter");
    seen_llvm_void_fn init_as = (seen_llvm_void_fn)dlsym(h, "LLVMInitializeAArch64AsmParser");
#else
    seen_llvm_void_fn init_ti = NULL, init_t = NULL, init_mc = NULL, init_ap = NULL, init_as = NULL;
#endif
    if (!init_ti || !init_t || !init_mc || !init_ap) {
        dlclose(h);
        g_seen_llvm_bridge.handle = NULL;
        return;
    }
    init_ti();
    init_t();
    init_mc();
    init_ap();
    if (init_as) init_as();
    g_seen_llvm_bridge.available = 1;
}

static char *seen_llvm_dup_seen_str(SeenString s) {
    int64_t n = seen_str_len(s);
    if (n < 0) n = 0;
    char *out = (char *)malloc((size_t)n + 1);
    if (!out) return NULL;
    const char *p = seen_str_ptr(&s);
    if (n > 0 && p) memcpy(out, p, (size_t)n);
    out[n] = '\0';
    return out;
}

int64_t seen_llvm_bridge_available(void) {
    seen_llvm_bridge_init_once();
    return g_seen_llvm_bridge.available ? 1 : 0;
}

int64_t seen_llvm_compile_ir_to_object(SeenString ir_path_s, SeenString obj_path_s,
    SeenString passes_s, SeenString cpu_s, int64_t opt_level, int64_t pic) {
    seen_llvm_bridge_init_once();
    if (!g_seen_llvm_bridge.available) return 1;

    char *ir_path = seen_llvm_dup_seen_str(ir_path_s);
    char *obj_path = seen_llvm_dup_seen_str(obj_path_s);
    char *passes = seen_llvm_dup_seen_str(passes_s);
    char *cpu = seen_llvm_dup_seen_str(cpu_s);
    if (!ir_path || !obj_path || !passes || !cpu) {
        free(ir_path); free(obj_path); free(passes); free(cpu);
        return 1;
    }

    int64_t rc = 1;
    SeenLLVMContextRef ctx = g_seen_llvm_bridge.ctx_create();
    SeenLLVMMemoryBufferRef buf = NULL;
    SeenLLVMModuleRef mod = NULL;
    SeenLLVMTargetRef target = NULL;
    SeenLLVMTargetMachineRef tm = NULL;
    char *msg = NULL;
    char *default_triple = NULL;

    if (!ctx) goto done;
    if (g_seen_llvm_bridge.buf_file(ir_path, &buf, &msg) != 0) {
        if (msg) { g_seen_llvm_bridge.dispose_msg(msg); msg = NULL; }
        goto done;
    }
    if (g_seen_llvm_bridge.parse_ir(ctx, buf, &mod, &msg) != 0 || !mod) {
        if (msg) { g_seen_llvm_bridge.dispose_msg(msg); msg = NULL; }
        goto done;
    }

    // LLVMCreateTargetMachine leaves TargetOptions.UseInitArray=false on ELF,
    // which emits legacy .ctors instead of .init_array. Fall back to llc/tpde
    // whenever the module registers global constructors or destructors.
    if (g_seen_llvm_bridge.get_named_global &&
        (g_seen_llvm_bridge.get_named_global(mod, "llvm.global_ctors") != NULL ||
         g_seen_llvm_bridge.get_named_global(mod, "llvm.global_dtors") != NULL)) {
        goto done;
    }

    const char *triple = g_seen_llvm_bridge.get_mod_triple ? g_seen_llvm_bridge.get_mod_triple(mod) : NULL;
    if (!triple || triple[0] == '\0') {
        default_triple = g_seen_llvm_bridge.get_triple();
        triple = default_triple;
    }
    if (g_seen_llvm_bridge.get_target(triple, &target, &msg) != 0 || !target) {
        if (msg) { g_seen_llvm_bridge.dispose_msg(msg); msg = NULL; }
        goto done;
    }

    int cg_opt = (int)opt_level;
    if (cg_opt < 0) cg_opt = 0;
    if (cg_opt > 3) cg_opt = 3;
    int reloc = pic ? 2 : 0; // LLVMRelocPIC = 2, LLVMRelocDefault = 0
    const char *cpu_arg = (cpu[0] != '\0' && strcmp(cpu, "native") != 0) ? cpu : "generic";
    tm = g_seen_llvm_bridge.create_tm(target, triple, cpu_arg, "", cg_opt, reloc, 0);
    if (!tm) goto done;

    if (passes[0] != '\0') {
        SeenLLVMPassBuilderOptionsRef pbo = g_seen_llvm_bridge.create_pbo();
        if (!pbo) goto done;
        SeenLLVMErrorRef err = g_seen_llvm_bridge.run_passes(mod, passes, tm, pbo);
        g_seen_llvm_bridge.dispose_pbo(pbo);
        if (err != NULL) {
            g_seen_llvm_bridge.consume_err(err);
            goto done;
        }
    }

    // LLVMObjectFile = 1
    if (g_seen_llvm_bridge.emit_file(tm, mod, obj_path, 1, &msg) != 0) {
        if (msg) { g_seen_llvm_bridge.dispose_msg(msg); msg = NULL; }
        goto done;
    }
    rc = 0;

done:
    if (tm) g_seen_llvm_bridge.dispose_tm(tm);
    if (default_triple) g_seen_llvm_bridge.dispose_msg(default_triple);
    if (mod) g_seen_llvm_bridge.dispose_mod(mod);
    if (ctx) g_seen_llvm_bridge.ctx_dispose(ctx);
    free(ir_path); free(obj_path); free(passes); free(cpu);
    return rc;
}

#else

int64_t seen_llvm_bridge_available(void) { return 0; }
int64_t seen_llvm_compile_ir_to_object(SeenString ir_path_s, SeenString obj_path_s,
    SeenString passes_s, SeenString cpu_s, int64_t opt_level, int64_t pic) {
    (void)ir_path_s; (void)obj_path_s; (void)passes_s;
    (void)cpu_s; (void)opt_level; (void)pic;
    return 1;
}

#endif
