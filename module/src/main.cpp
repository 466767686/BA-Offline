// 蔚蓝档案日服 LSPosed 原生模块: 跟随游戏启动注入, ImGui 面板 + 战斗外挂
// 构建: 见 build_mod.sh (bionic 链接 + 打包成 LSPosed 模块 APK)
#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdarg.h>
#include <sys/mman.h>
#include <time.h>
#include <pthread.h>

#include "imgui.h"
#include "imgui_impl_opengl3.h"

// ============ LSPosed 原生 API 契约 ============
typedef int (*HookFunType)(void* func, void* replace, void** backup);
typedef int (*UnhookFunType)(void* func);
typedef void (*NativeOnModuleLoaded)(const char* name, void* handle);
typedef struct { uint32_t version; HookFunType hookFunc; UnhookFunType unhookFunc; } NativeAPIEntries;
typedef NativeOnModuleLoaded (*NativeInit)(const NativeAPIEntries* entries);
static HookFunType g_lspHook = NULL;

// ============ bionic 兼容桩 (静态 libstdc++ 引用 glibc 符号) ============
extern "C" int __cxa_atexit(void (*func)(void*), void* arg, void* dso);
extern "C" int atexit(void (*func)(void)) {
  return __cxa_atexit((void (*)(void*))func, (void*)0, (void*)0);
}
extern "C" int __isoc23_vsscanf(const char* s, const char* fmt, va_list ap) {
  // 注意: glibc 头文件会把 vsscanf 重定向到 __isoc23_vsscanf, 直接调 vsscanf 会无限递归
  typedef int (*vs_t)(const char*, const char*, va_list);
  static vs_t real_vs = NULL;
  if (!real_vs) real_vs = (vs_t)dlsym(RTLD_DEFAULT, "vsscanf");
  if (!real_vs) real_vs = (vs_t)dlsym(RTLD_DEFAULT, "__isoc99_vsscanf");
  return real_vs ? real_vs(s, fmt, ap) : -1;
}
extern "C" int __isoc23_sscanf(const char* s, const char* fmt, ...) {
  va_list ap; va_start(ap, fmt);
  int r = __isoc23_vsscanf(s, fmt, ap); va_end(ap); return r;
}
extern "C" void __assert_fail(const char* a, const char* f, unsigned l, const char* fn) {
  (void)a; (void)f; (void)l; (void)fn; __builtin_trap();
}

// ============ 基础 ============
#define FLAG_PATH "/data/user/0/com.YostarJP.BlueArchive/files/ba_cheat_flags"
static volatile int g_flag_cd = 0, g_flag_kill = 0, g_flag_god = 0;
static volatile int g_resumed = 0;
static volatile int g_il2cpp_bound = 0;
static volatile int g_hook_ok = 0;
static volatile int g_hook_total = 0;
#define GM_VERSION "1.0.14"

static void hlog(const char* msg) {
  int fd = open("/data/user/0/com.YostarJP.BlueArchive/files/ba_hook.log", O_WRONLY|O_CREAT|O_APPEND, 0666);
  if (fd < 0) return;
  write(fd, msg, strlen(msg));
  close(fd);
}
static void hlogf(const char* fmt, ...) {
  char buf[256];
  va_list ap; va_start(ap, fmt);
  vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  hlog(buf);
}
static int flag_on(const char* key) {
  int fd = open(FLAG_PATH, O_RDONLY);
  if (fd < 0) return 0;
  char buf[256] = {0}; read(fd, buf, sizeof(buf)-1); close(fd);
  char pat[32]; snprintf(pat, sizeof(pat), "%s=1", key);
  return strstr(buf, pat) != NULL;
}
static void refresh_flags() {
  g_flag_cd = flag_on("0cd");
  g_flag_kill = flag_on("kill");
  g_flag_god = flag_on("god");
}
static void save_flags(int cd, int kill, int god) {
  FILE* f = fopen(FLAG_PATH, "w");
  if (!f) return;
  fprintf(f, "0cd=%d\nkill=%d\ngod=%d\nhooks=1\n", cd ? 1 : 0, kill ? 1 : 0, god ? 1 : 0);
  fclose(f);
}
static uint64_t find_base(const char* pattern) {
  FILE* f = fopen("/proc/self/maps", "r");
  if (!f) return 0;
  char line[512]; uint64_t base = 0;
  while (fgets(line, sizeof(line), f)) {
    if (strstr(line, pattern)) { sscanf(line, "%llx-", (unsigned long long*)&base); break; }
  }
  fclose(f);
  return base;
}
static void* mem_elf_sym(uint64_t base, const char* name) {
  if (!base) return NULL;
  uint8_t* hdr = (uint8_t*)base;
  if (hdr[0] != 0x7f || hdr[1] != 'E') return NULL;
  uint64_t phoff = *(uint64_t*)(hdr + 0x20);
  uint16_t phentsize = *(uint16_t*)(hdr + 0x36);
  uint16_t phnum = *(uint16_t*)(hdr + 0x38);
  uint64_t dyn_off = 0, dyn_sz = 0;
  for (int i = 0; i < phnum; i++) {
    uint8_t* ph = hdr + phoff + i * phentsize;
    if (*(uint32_t*)(ph + 0) == 2) { dyn_off = *(uint64_t*)(ph + 0x10); dyn_sz = *(uint64_t*)(ph + 0x28); break; }
  }
  if (!dyn_off) return NULL;
  uint64_t strtab = 0, symtab = 0, syment = 0;
  uint8_t* dyn = hdr + dyn_off;
  for (uint64_t off = 0; off < dyn_sz; off += 16) {
    uint64_t tag = *(uint64_t*)(dyn + off), val = *(uint64_t*)(dyn + off + 8);
    if (tag == 5) strtab = val; else if (tag == 6) symtab = val; else if (tag == 11) syment = val;
  }
  if (!strtab || !symtab || !syment) return NULL;
  uint8_t* st = hdr + strtab, *sy = hdr + symtab;
  for (uint64_t i = 0; ; i++) {
    uint8_t* ent = sy + i * syment;
    uint32_t nameoff = *(uint32_t*)(ent + 0);
    if (nameoff == 0) continue;
    if (strcmp((const char*)(st + nameoff), name) == 0)
      return (void*)(base + *(uint64_t*)(ent + 8));
  }
}

// ============ il2cpp ============
static void* (*il2cpp_domain_get)(void);
static void** (*il2cpp_domain_get_assemblies)(void*, size_t*);
static void* (*il2cpp_assembly_get_image)(void*);
static uint32_t (*il2cpp_image_get_class_count)(void*);
static void* (*il2cpp_image_get_class)(void*, uint32_t);
static const char* (*il2cpp_class_get_name)(void*);
static const char* (*il2cpp_class_get_namespace)(void*);
static void** (*il2cpp_class_get_methods)(void*, void**);
static int (*il2cpp_class_get_method_count)(void*);
static const char* (*il2cpp_method_get_name)(void*);
static void* (*il2cpp_method_get_return_type)(void*);
static int (*il2cpp_type_get_type)(void*);
static void* (*il2cpp_thread_attach)(void*);
static void* (*il2cpp_object_get_class)(void*);
static int (*il2cpp_method_get_param_count)(void*);

static void bind_il2cpp() {
  uint64_t b = find_base("libil2cpp");
  if (!b) return;
  il2cpp_domain_get = (void*(*)(void))mem_elf_sym(b, "il2cpp_domain_get");
  il2cpp_domain_get_assemblies = (void**(*)(void*, size_t*))mem_elf_sym(b, "il2cpp_domain_get_assemblies");
  il2cpp_assembly_get_image = (void*(*)(void*))mem_elf_sym(b, "il2cpp_assembly_get_image");
  il2cpp_image_get_class_count = (uint32_t(*)(void*))mem_elf_sym(b, "il2cpp_image_get_class_count");
  il2cpp_image_get_class = (void*(*)(void*, uint32_t))mem_elf_sym(b, "il2cpp_image_get_class");
  il2cpp_class_get_name = (const char*(*)(void*))mem_elf_sym(b, "il2cpp_class_get_name");
  il2cpp_class_get_namespace = (const char*(*)(void*))mem_elf_sym(b, "il2cpp_class_get_namespace");
  il2cpp_class_get_methods = (void**(*)(void*, void**))mem_elf_sym(b, "il2cpp_class_get_methods");
  il2cpp_class_get_method_count = (int(*)(void*))mem_elf_sym(b, "il2cpp_class_get_method_count");
  il2cpp_method_get_name = (const char*(*)(void*))mem_elf_sym(b, "il2cpp_method_get_name");
  il2cpp_method_get_return_type = (void*(*)(void*))mem_elf_sym(b, "il2cpp_method_get_return_type");
  il2cpp_type_get_type = (int(*)(void*))mem_elf_sym(b, "il2cpp_type_get_type");
  il2cpp_thread_attach = (void*(*)(void*))mem_elf_sym(b, "il2cpp_thread_attach");
  il2cpp_object_get_class = (void*(*)(void*))mem_elf_sym(b, "il2cpp_object_get_class");
  il2cpp_method_get_param_count = (int(*)(void*))mem_elf_sym(b, "il2cpp_method_get_param_count");
  g_il2cpp_bound = (il2cpp_domain_get && il2cpp_domain_get_assemblies) ? 1 : 0;
}

static int type_is_float(void* t) {
  if (!t || !il2cpp_type_get_type) return 0;
  int ty = il2cpp_type_get_type(t);
  return ty == 12 || ty == 13;
}

// 用 LSPosed 的 hookFunc 挂钩: mode 0=返回0(带开关) 1=整数x999 2=浮点x999
static uint32_t stub_ret0[4] = { 0xD2800000, 0xD65F03C0, 0, 0 }; // mov x0,#0; ret
static int g_hooked = 0;
static void hook_one(void* m, const char* key, int mode) {
  (void)key; (void)mode;
  if (!g_lspHook || !m) return;
  // MVP: 0CD/无敌/伤害统一先挂"返回0"桩验证通道, 战斗钩子细调下一版
  void* bk = NULL;
  if (g_lspHook(m, (void*)stub_ret0, &bk) == 0) g_hooked++;
}

static void scan_and_hook() {
  if (!il2cpp_domain_get || !il2cpp_domain_get_assemblies) return;
  size_t count = 0;
  void** asms = il2cpp_domain_get_assemblies(il2cpp_domain_get(), &count);
  for (size_t ai = 0; ai < count; ai++) {
    void* image = il2cpp_assembly_get_image(asms[ai]);
    if (!image || !il2cpp_image_get_class_count) continue;
    uint32_t cc = il2cpp_image_get_class_count(image);
    for (uint32_t ci = 0; ci < cc; ci++) {
      void* cls = il2cpp_image_get_class(image, ci);
      const char* cn = il2cpp_class_get_name(cls);
      if (!cn) continue;
      int cost_cls = strstr(cn, "Skill") || strstr(cn, "Cost");
      int dmg_cls = strstr(cn, "Damage") || strstr(cn, "CharacterStat") || strstr(cn, "Battle");
      int hp_cls = strstr(cn, "Battle") || strstr(cn, "Character");
      void* iter = NULL;
      void* m = NULL;
      while ((m = il2cpp_class_get_methods(cls, &iter)) != NULL) {
        const char* mn = il2cpp_method_get_name(m);
        if (!mn) continue;
        if (cost_cls && (strstr(mn, "Cost") || strstr(mn, "GetCost"))) {
          hook_one(m, "0cd", 0);
        } else if (dmg_cls && (strstr(mn, "CalculateDamage") || strstr(mn, "GetDamage") || strstr(mn, "CalculateFinalDamage"))) {
          hook_one(m, "kill", type_is_float(il2cpp_method_get_return_type(m)) ? 2 : 1);
        } else if (hp_cls && (strstr(mn, "TakeDamage") || strstr(mn, "ApplyDamage") || strstr(mn, "ReceiveDamage"))) {
          hook_one(m, "god", 0);
        }
      }
    }
  }
}

// ============ il2cpp 方法发现 ============
static int il2cpp_discover_done = 0;
static void il2cpp_discover() {
  if (il2cpp_discover_done) return;
  il2cpp_discover_done = 1;
  if (!il2cpp_domain_get || !il2cpp_domain_get_assemblies) return;
  FILE* f = fopen("/data/user/0/com.YostarJP.BlueArchive/files/ba_il2cpp_disc.txt", "w");
  if (!f) return;
  fprintf(f, "# bind domain=%p assemblies=%p attach=%p\n",
          (void*)il2cpp_domain_get, (void*)il2cpp_domain_get_assemblies, (void*)il2cpp_thread_attach);
  size_t count = 0;
  void** asms = il2cpp_domain_get_assemblies(il2cpp_domain_get(), &count);
  fprintf(f, "# assemblies=%zu\n", count);
  for (size_t ai = 0; ai < count; ai++) {
    void* image = il2cpp_assembly_get_image(asms[ai]);
    if (!image || !il2cpp_image_get_class_count) continue;
    uint32_t cc = il2cpp_image_get_class_count(image);
    for (uint32_t ci = 0; ci < cc; ci++) {
      void* cls = il2cpp_image_get_class(image, ci);
      const char* cn = il2cpp_class_get_name ? il2cpp_class_get_name(cls) : NULL;
      const char* ns = il2cpp_class_get_namespace ? il2cpp_class_get_namespace(cls) : NULL;
      if (!cn) continue;
      int cls_hit = (strstr(cn, "Skill") || strstr(cn, "Damage") || strstr(cn, "Cost") ||
                     strstr(cn, "Hp") || strstr(cn, "HP") || strstr(cn, "Health") ||
                     strstr(cn, "Attack") || strstr(cn, "Battle"));
      int cls_full = (strcmp(cn, "BattleEntity") == 0 || strcmp(cn, "SkillActor") == 0 ||
                      strcmp(cn, "BattleItem") == 0 || strcmp(cn, "DamageCalculator") == 0 ||
                      strcmp(cn, "SkillCardService") == 0);
      if (!cls_hit && !cls_full) continue;
      void* iter = NULL;
      void* m = NULL;
      while ((m = il2cpp_class_get_methods(cls, &iter)) != NULL) {
        const char* mn = il2cpp_method_get_name(m);
        if (!mn) continue;
        int hit = (strstr(mn, "Cost") || strstr(mn, "Damage") || strstr(mn, "Hp") ||
                   strstr(mn, "HP") || strstr(mn, "Health") || strstr(mn, "Attack") ||
                   strstr(mn, "Skill") || strstr(mn, "Hit"));
        if (!hit && !cls_full) continue;
        int pc = il2cpp_method_get_param_count ? il2cpp_method_get_param_count(m) : -1;
        void* rt = il2cpp_method_get_return_type ? il2cpp_method_get_return_type(m) : NULL;
        int rtkind = (rt && il2cpp_type_get_type) ? il2cpp_type_get_type(rt) : -1;
        void* code = *(void**)m;
        fprintf(f, "%s.%s | %s | params=%d | rt=%d | pc=%p\n",
                ns ? ns : "", cn, mn, pc, rtkind, code);
      }
    }
  }
  fclose(f);
}

// ============ ImGui 面板 (SurfaceView 上自有 EGL 上下文) ============
#include <jni.h>
#include <GLES2/gl2.h>

typedef void* EGLDisplay;
typedef void* EGLContext;
typedef void* EGLSurface;
typedef void* EGLConfig;
typedef int32_t EGLint;
typedef uint32_t EGLBoolean;
struct ANativeWindow;
extern "C" {
ANativeWindow* ANativeWindow_fromSurface(JNIEnv* env, jobject surface);
int32_t ANativeWindow_getWidth(ANativeWindow* window);
int32_t ANativeWindow_getHeight(ANativeWindow* window);
void ANativeWindow_release(ANativeWindow* window);
EGLDisplay eglGetDisplay(void* display_id);
EGLBoolean eglInitialize(EGLDisplay dpy, EGLint* major, EGLint* minor);
EGLBoolean eglChooseConfig(EGLDisplay dpy, const EGLint* attrib_list, EGLConfig* configs, EGLint config_size, EGLint* num_config);
EGLSurface eglCreateWindowSurface(EGLDisplay dpy, EGLConfig config, void* win, const EGLint* attrib_list);
EGLContext eglCreateContext(EGLDisplay dpy, EGLConfig config, EGLContext share_context, const EGLint* attrib_list);
EGLBoolean eglMakeCurrent(EGLDisplay dpy, EGLSurface draw, EGLSurface read, EGLContext ctx);
EGLBoolean eglSwapBuffers(EGLDisplay dpy, EGLSurface surface);
EGLBoolean eglDestroySurface(EGLDisplay dpy, EGLSurface surface);
EGLBoolean eglDestroyContext(EGLDisplay dpy, EGLContext ctx);
EGLBoolean eglTerminate(EGLDisplay dpy);
EGLint eglGetError(void);
}
#define EGL_DEFAULT_DISPLAY ((void*)0)
#define EGL_NONE 0x3038
#define EGL_RED_SIZE 0x3024
#define EGL_GREEN_SIZE 0x3023
#define EGL_BLUE_SIZE 0x3022
#define EGL_ALPHA_SIZE 0x3021
#define EGL_SURFACE_TYPE 0x3033
#define EGL_WINDOW_BIT 0x0004
#define EGL_RENDERABLE_TYPE 0x3040
#define EGL_OPENGL_ES2_BIT 0x0004
#define EGL_CONTEXT_CLIENT_VERSION 0x3098

static ANativeWindow* g_ov_win = NULL;
static volatile int g_ov_running = 0;
static pthread_t g_ov_thread;
static double g_last = 0;
static volatile float g_mx = -10000, g_my = -10000;
static volatile int g_mdown = 0;
static volatile float g_rect_x = 0, g_rect_y = 0, g_rect_w = 0, g_rect_h = 0;

#define kAccent ImVec4(0.40f, 0.72f, 1.00f, 1.00f)
#define kMuted  ImVec4(0.60f, 0.67f, 0.80f, 1.00f)
#define kGood   ImVec4(0.36f, 0.92f, 0.62f, 1.00f)
#define kWarn   ImVec4(1.00f, 0.74f, 0.32f, 1.00f)

static double gm_now() {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static void gm_apply_theme() {
  ImGuiStyle& st = ImGui::GetStyle();
  st.WindowRounding = 16.0f;
  st.WindowBorderSize = 1.0f;
  st.WindowPadding = ImVec2(22.0f, 18.0f);
  st.FrameRounding = 8.0f;
  st.GrabRounding = 8.0f;
  st.ScrollbarRounding = 8.0f;
  st.ItemSpacing = ImVec2(10.0f, 10.0f);
  st.ItemInnerSpacing = ImVec2(8.0f, 6.0f);
  st.Colors[ImGuiCol_Text] = ImVec4(0.93f, 0.95f, 0.99f, 1.00f);
  st.Colors[ImGuiCol_TextDisabled] = kMuted;
  st.Colors[ImGuiCol_WindowBg] = ImVec4(0.047f, 0.058f, 0.090f, 0.96f);
  st.Colors[ImGuiCol_Border] = ImVec4(0.24f, 0.42f, 0.72f, 0.55f);
  st.Colors[ImGuiCol_TitleBg] = ImVec4(0.055f, 0.071f, 0.110f, 0.98f);
  st.Colors[ImGuiCol_TitleBgActive] = ImVec4(0.085f, 0.120f, 0.200f, 0.98f);
  st.Colors[ImGuiCol_TitleBgCollapsed] = ImVec4(0.055f, 0.071f, 0.110f, 0.92f);
  st.Colors[ImGuiCol_Button] = ImVec4(0.12f, 0.18f, 0.30f, 1.00f);
  st.Colors[ImGuiCol_ButtonHovered] = ImVec4(0.16f, 0.26f, 0.44f, 1.00f);
  st.Colors[ImGuiCol_ButtonActive] = ImVec4(0.20f, 0.33f, 0.56f, 1.00f);
  st.Colors[ImGuiCol_Separator] = ImVec4(0.20f, 0.30f, 0.46f, 0.70f);
  st.Colors[ImGuiCol_CheckMark] = kAccent;
}

// Full-row card with a title, description and a custom toggle switch.
static bool gm_toggle_card(const char* id, const char* title, const char* desc, bool* value) {
  ImGui::PushID(id);
  ImDrawList* dl = ImGui::GetWindowDrawList();
  ImVec2 p = ImGui::GetCursorScreenPos();
  float w = ImGui::GetContentRegionAvail().x;
  const float h = 92.0f;
  ImGui::InvisibleButton("##card", ImVec2(w, h));
  bool hovered = ImGui::IsItemHovered();
  bool clicked = ImGui::IsItemClicked();
  if (clicked) *value = !*value;

  ImU32 bg = *value ? IM_COL32(26, 44, 74, 240)
                    : (hovered ? IM_COL32(26, 33, 49, 238) : IM_COL32(18, 23, 36, 235));
  ImU32 border = *value ? IM_COL32(72, 148, 255, 190) : IM_COL32(56, 66, 90, 200);
  dl->AddRectFilled(p, ImVec2(p.x + w, p.y + h), bg, 12.0f);
  dl->AddRect(p, ImVec2(p.x + w, p.y + h), border, 12.0f, 0, 1.5f);
  if (*value)
    dl->AddRectFilled(ImVec2(p.x + 10.0f, p.y + 16.0f), ImVec2(p.x + 14.0f, p.y + h - 16.0f),
                      IM_COL32(94, 176, 255, 255), 2.0f);

  ImFont* font = ImGui::GetFont();
  float fs = ImGui::GetFontSize();
  dl->AddText(font, fs, ImVec2(p.x + 28.0f, p.y + 16.0f), IM_COL32(240, 245, 255, 255), title);
  dl->AddText(font, fs * 0.72f, ImVec2(p.x + 28.0f, p.y + 20.0f + fs),
              IM_COL32(150, 166, 194, 255), desc);

  const float sw = 58.0f, sh = 30.0f;
  ImVec2 sp(p.x + w - sw - 22.0f, p.y + (h - sh) * 0.5f);
  ImU32 track = *value ? IM_COL32(64, 148, 255, 255)
                       : (hovered ? IM_COL32(70, 80, 102, 255) : IM_COL32(58, 66, 84, 255));
  dl->AddRectFilled(sp, ImVec2(sp.x + sw, sp.y + sh), track, sh * 0.5f);
  float kr = sh * 0.5f - 4.0f;
  float kx = *value ? sp.x + sw - sh * 0.5f : sp.x + sh * 0.5f;
  dl->AddCircleFilled(ImVec2(kx, sp.y + sh * 0.5f), kr, IM_COL32(246, 249, 255, 255));
  ImGui::PopID();
  return clicked;
}

static void draw_panel() {
  refresh_flags();
  static double last = 0.0;
  static float fps = 60.0f;
  double now = gm_now();
  double dt = last > 0.0 ? now - last : 0.016;
  if (dt > 0.0001) fps = fps * 0.90f + (float)(1.0 / dt) * 0.10f;
  last = now;

  ImGui_ImplOpenGL3_NewFrame();
  ImGui::NewFrame();
  ImGui::SetNextWindowPos(ImVec2(48.0f, 72.0f), ImGuiCond_FirstUseEver);
  ImGui::SetNextWindowSize(ImVec2(800.0f, 740.0f), ImGuiCond_FirstUseEver);
  bool open = ImGui::Begin("Schale GM Toolkit", NULL);
  if (open) {
    ImGui::TextColored(kAccent, "SCHALE GM TOOLKIT");
    {
      char ver[32];
      snprintf(ver, sizeof(ver), "v" GM_VERSION);
      float vw = ImGui::CalcTextSize(ver).x;
      ImGui::SameLine(ImGui::GetWindowWidth() - vw - 22.0f);
      ImGui::TextDisabled("%s", ver);
    }
    ImGui::TextColored(kMuted, "LSPOSED  //  BLUE ARCHIVE JP");

    {
      char status[160];
      snprintf(status, sizeof(status), "%s | HOOKS %d/%d | FPS %.0f",
               g_il2cpp_bound ? "READY" : "WAITING", (int)g_hook_ok, (int)g_hook_total, fps);
      ImGui::TextColored(g_il2cpp_bound ? kGood : kWarn, "%s", status);
    }

    ImGui::Spacing();
    ImGui::Separator();
    ImGui::Spacing();

    ImGui::TextColored(kAccent, "BATTLE ASSIST");
    ImGui::Spacing();

    bool cd = g_flag_cd != 0;
    bool kill = g_flag_kill != 0;
    bool god = g_flag_god != 0;
    if (gm_toggle_card("cd", "ZERO COST", "Skill cards ignore their COST requirement", &cd)) {
      save_flags(cd, kill, god);
    }
    if (gm_toggle_card("kill", "INSTANT KILL", "Enemies drop to 0 HP when damaged", &kill)) {
      save_flags(cd, kill, god);
    }
    if (gm_toggle_card("god", "GOD MODE", "Your students never lose HP", &god)) {
      save_flags(cd, kill, god);
    }

    ImGui::Spacing();
    if (ImGui::Button("DISABLE ALL")) {
      save_flags(0, 0, 0);
    }
    ImGui::SameLine();
    ImGui::TextDisabled("Auto-saved");

    ImGui::Spacing();
    ImGui::Separator();
    ImGui::TextDisabled("Drag to move  |  Arrow to collapse");
  }
  {
    ImVec2 wp = ImGui::GetWindowPos();
    ImVec2 ws = ImGui::GetWindowSize();
    g_rect_x = wp.x; g_rect_y = wp.y; g_rect_w = ws.x; g_rect_h = ws.y;
  }
  ImGui::End();
  ImGui::Render();
  ImGui_ImplOpenGL3_RenderDrawData(ImGui::GetDrawData());
}

static void* overlay_thread(void*) {
  EGLDisplay dpy = eglGetDisplay(EGL_DEFAULT_DISPLAY);
  if (dpy == NULL) return NULL;
  EGLint major = 0, minor = 0;
  if (!eglInitialize(dpy, &major, &minor)) return NULL;
  const EGLint attribs[] = {
    EGL_SURFACE_TYPE, EGL_WINDOW_BIT,
    EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
    EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
    EGL_NONE
  };
  EGLConfig cfg; EGLint n = 0;
  if (!eglChooseConfig(dpy, attribs, &cfg, 1, &n) || n < 1) { eglTerminate(dpy); return NULL; }
  EGLint surfattr[] = { EGL_NONE };
  EGLSurface surf = eglCreateWindowSurface(dpy, cfg, (void*)g_ov_win, surfattr);
  if (surf == NULL) { eglTerminate(dpy); return NULL; }
  EGLint ctxattr[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
  EGLContext ctx = eglCreateContext(dpy, cfg, NULL, ctxattr);
  if (ctx == NULL) { eglDestroySurface(dpy, surf); eglTerminate(dpy); return NULL; }
  eglMakeCurrent(dpy, surf, surf, ctx);

  if (ImGui::GetCurrentContext()) ImGui::DestroyContext();
  ImGui::CreateContext();
  ImGuiIO& io = ImGui::GetIO();
  {
    const char* fonts[] = {
      "/system/fonts/Roboto-Regular.ttf",
      "/system/fonts/NotoSansCJK-Regular.ttc",
      "/system/fonts/DroidSans.ttf",
    };
    ImFont* f = NULL;
    for (int fi = 0; fi < 3 && !f; fi++) {
      f = io.Fonts->AddFontFromFileTTF(fonts[fi], 40.0f);
    }
    if (!f) {
      io.Fonts->AddFontDefault();
      io.FontGlobalScale = 3.0f;
    }
  }
  ImGui::StyleColorsDark();
  gm_apply_theme();
  int w = ANativeWindow_getWidth(g_ov_win);
  int h = ANativeWindow_getHeight(g_ov_win);
  if (w <= 0) w = 1080;
  if (h <= 0) h = 2400;
  io.DisplaySize = ImVec2((float)w, (float)h);
  if (!ImGui_ImplOpenGL3_Init("#version 100")) {
    hlog("overlay: ImGui OpenGL3 backend init failed\n");
    ImGui::DestroyContext();
    eglMakeCurrent(dpy, NULL, NULL, NULL);
    eglDestroySurface(dpy, surf);
    eglDestroyContext(dpy, ctx);
    eglTerminate(dpy);
    return NULL;
  }
  hlogf("overlay: ready (%dx%d)\n", w, h);

  int was_down = 0;
  while (g_ov_running) {
    io.AddMousePosEvent(g_mx, g_my);
    int d = g_mdown;
    if (d != was_down) { io.AddMouseButtonEvent(0, d != 0); was_down = d; }
    w = ANativeWindow_getWidth(g_ov_win);
    h = ANativeWindow_getHeight(g_ov_win);
    if (w <= 0) w = 1080;
    if (h <= 0) h = 2400;
    io.DisplaySize = ImVec2((float)w, (float)h);
    glViewport(0, 0, w, h);
    glClearColor(0, 0, 0, 0);
    glClear(GL_COLOR_BUFFER_BIT);
    draw_panel();
    eglSwapBuffers(dpy, surf);
    usleep(16000);
  }
  ImGui_ImplOpenGL3_Shutdown();
  ImGui::DestroyContext();
  eglMakeCurrent(dpy, NULL, NULL, NULL);
  eglDestroySurface(dpy, surf);
  eglDestroyContext(dpy, ctx);
  eglTerminate(dpy);
  return NULL;
}

extern "C" JNIEXPORT void JNICALL
Java_dev_schale_gmtoolkit_NativeModule_nativeSurfaceCreated(JNIEnv* env, jclass c, jobject surface) {
  (void)c;
  if (g_ov_running) return;
  g_ov_win = ANativeWindow_fromSurface(env, surface);
  if (!g_ov_win) return;
  g_ov_running = 1;
  pthread_create(&g_ov_thread, NULL, overlay_thread, NULL);
}

extern "C" JNIEXPORT void JNICALL
Java_dev_schale_gmtoolkit_NativeModule_nativeSurfaceChanged(JNIEnv* env, jclass c, jint w, jint h) {
  (void)env; (void)c; (void)w; (void)h;
}

extern "C" JNIEXPORT void JNICALL
Java_dev_schale_gmtoolkit_NativeModule_nativeSurfaceDestroyed(JNIEnv* env, jclass c) {
  (void)env; (void)c;
  if (g_ov_running) { g_ov_running = 0; pthread_join(g_ov_thread, NULL); }
  if (g_ov_win) { ANativeWindow_release(g_ov_win); g_ov_win = NULL; }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_dev_schale_gmtoolkit_NativeModule_nativeTouch(JNIEnv* env, jclass c, jint action, jfloat x, jfloat y) {
  (void)env; (void)c;
  g_mx = x; g_my = y;
  jboolean inside = (x >= g_rect_x && x <= g_rect_x + g_rect_w && y >= g_rect_y && y <= g_rect_y + g_rect_h);
  if (action == 0) { // DOWN
    if (inside) g_mdown = 1;
    return inside;
  }
  if (action == 2) { // UP / CANCEL
    int was_down = g_mdown;
    g_mdown = 0;
    return was_down || inside;
  }
  return g_mdown || inside; // MOVE: keep capture while the panel owns the touch
}

// ============ 正式作弊钩子 ============
static void* find_class_by_name(const char* ns_target, const char* cls_target) {
  if (!il2cpp_domain_get || !il2cpp_domain_get_assemblies) return NULL;
  size_t count = 0;
  void** asms = il2cpp_domain_get_assemblies(il2cpp_domain_get(), &count);
  for (size_t ai = 0; ai < count; ai++) {
    void* image = il2cpp_assembly_get_image(asms[ai]);
    if (!image || !il2cpp_image_get_class_count) continue;
    uint32_t cc = il2cpp_image_get_class_count(image);
    for (uint32_t ci = 0; ci < cc; ci++) {
      void* cls = il2cpp_image_get_class(image, ci);
      const char* cn = il2cpp_class_get_name(cls);
      if (!cn || strcmp(cn, cls_target) != 0) continue;
      if (ns_target) {
        const char* ns = il2cpp_class_get_namespace ? il2cpp_class_get_namespace(cls) : NULL;
        if (!ns || strcmp(ns, ns_target) != 0) continue;
      }
      return cls;
    }
  }
  return NULL;
}

static void* find_method_code(void* cls, const char* name, int params) {
  if (!cls) return NULL;
  void* iter = NULL;
  void* m = NULL;
  while ((m = il2cpp_class_get_methods(cls, &iter)) != NULL) {
    const char* mn = il2cpp_method_get_name(m);
    if (!mn || strcmp(mn, name) != 0) continue;
    int pc = il2cpp_method_get_param_count ? il2cpp_method_get_param_count(m) : -1;
    if (params >= 0 && pc != params) continue;
    void* code = *(void**)m;
    if (!code) continue;
    return code;
  }
  return NULL;
}

// --- 0CD hooks ---
static int (*orig_IsCostEnough)(void*, void*, void*);
static int my_IsCostEnough(void* a, void* b, void* c) {
  if (g_flag_cd) return 1;
  return orig_IsCostEnough ? orig_IsCostEnough(a, b, c) : 0;
}
static int (*orig_IsMinCostEnough)(void*, void*);
static int my_IsMinCostEnough(void* a, void* b) {
  if (g_flag_cd) return 1;
  return orig_IsMinCostEnough ? orig_IsMinCostEnough(a, b) : 0;
}
static int (*orig_IsCostEnoughIncludeUseReadySkill)(void*, void*, void*, void*);
static int my_IsCostEnoughIncludeUseReadySkill(void* a, void* b, void* c, void* d) {
  if (g_flag_cd) return 1;
  return orig_IsCostEnoughIncludeUseReadySkill ? orig_IsCostEnoughIncludeUseReadySkill(a, b, c, d) : 0;
}
static int (*orig_GetSkillTotalCost)(void*, void*, void*);
static int my_GetSkillTotalCost(void* a, void* b, void* c) {
  if (g_flag_cd) return 0;
  return orig_GetSkillTotalCost ? orig_GetSkillTotalCost(a, b, c) : 0;
}
static int (*orig_GetSkillMinCost)(void*, void*);
static int my_GetSkillMinCost(void* a, void* b) {
  if (g_flag_cd) return 0;
  return orig_GetSkillMinCost ? orig_GetSkillMinCost(a, b) : 0;
}
static int (*orig_GetExtraCostValue)(void*, void*);
static int my_GetExtraCostValue(void* a, void* b) {
  if (g_flag_cd) return 0;
  return orig_GetExtraCostValue ? orig_GetExtraCostValue(a, b) : 0;
}

// --- damage x999 hook ---
static long (*orig_CalcDamagePower)(void*);
static int g_dmgpower_logged = 0;
static long my_CalcDamagePower(void* a) {
  long r = orig_CalcDamagePower ? orig_CalcDamagePower(a) : 0;
  if (g_dmgpower_logged < 8) { g_dmgpower_logged++; hlogf("CalcDamagePower r=%ld flag=%d\n", r, g_flag_kill); }
  // 注意：这个函数敌我共用，乘倍率会让敌方伤害也变高；先不再乘
  return r;
}

static long (*orig_get_HitPoint)(void*);
static int (*orig_get_TacticEntityType)(void*);
static int (*orig_get_SquadType)(void*);
static void (*orig_SetHitPoint)(void*, long);
static void (*orig_set_HitPoint)(void*, long);
static long (*orig_AddHitPoint)(void*, long);
static int g_sethp_logged = 0;

static void hp_log(void* self, const char* tag, long v) {
  if (g_sethp_logged >= 30) return;
  g_sethp_logged++;
  const char* cname = "?";
  if (il2cpp_object_get_class && il2cpp_class_get_name) {
    void* oc = il2cpp_object_get_class(self);
    if (oc) cname = il2cpp_class_get_name(oc);
  }
  long cur = orig_get_HitPoint ? orig_get_HitPoint(self) : -1;
  int tet = orig_get_TacticEntityType ? orig_get_TacticEntityType(self) : -1;
  int sqt = orig_get_SquadType ? orig_get_SquadType(self) : -1;
  hlogf("%s cls=%s cur=%ld v=%ld tet=%d sqt=%d god=%d kill=%d\n", tag, cname?cname:"?", cur, v, tet, sqt, g_flag_god, g_flag_kill);
}

static int is_student(void* self) {
  if (orig_get_TacticEntityType) {
    int tet = orig_get_TacticEntityType(self);
    if (tet == 1) return 1;   // TacticEntityType.Student
  }
  return 0;
}

// 学生（玩家）血量不许下降 = 无敌
static long hp_filter(void* self, long v) {
  long cur = orig_get_HitPoint ? orig_get_HitPoint(self) : -1;
  if (cur >= 0 && v < cur) {
    if (g_flag_god && is_student(self)) return cur;      // 玩家学生：掉血无效 = 无敌
    if (g_flag_kill && !is_student(self)) return 0;       // 敌人受伤直接归零 = 秒杀
  }
  return v;
}

static void my_SetHitPoint(void* self, long v) {
  hp_log(self, "SetHitPoint", v);
  long nv = hp_filter(self, v);
  if (orig_SetHitPoint) orig_SetHitPoint(self, nv);
}

static void my_set_HitPoint(void* self, long v) {
  hp_log(self, "set_HitPoint", v);
  long nv = hp_filter(self, v);
  if (orig_set_HitPoint) orig_set_HitPoint(self, nv);
}

static long my_AddHitPoint(void* self, long d) {
  hp_log(self, "AddHitPoint", d);
  if (d < 0) {
    // 学生受伤：无敌（血量不变）
    if (g_flag_god && is_student(self)) {
      return orig_get_HitPoint ? orig_get_HitPoint(self) : 0;
    }
    // 敌人受伤：秒杀（HP 直接干到 0）
    if (g_flag_kill && !is_student(self)) {
      long cur = orig_get_HitPoint ? orig_get_HitPoint(self) : 0;
      if (cur > 0 && orig_AddHitPoint) return orig_AddHitPoint(self, -(cur + 1));
      return 0;
    }
  }
  return orig_AddHitPoint ? orig_AddHitPoint(self, d) : 0;
}

static void gm_install_hook(void* code, void* replace, void** backup) {
  if (!g_lspHook || !code) return;
  g_hook_total++;
  if (g_lspHook(code, replace, backup) == 0) g_hook_ok++;
}

static void install_hooks() {
  if (!g_lspHook) return;
  void* cls = find_class_by_name("MX.Logic.Services", "SkillCardService");
  if (cls) {
    void* code;
    code = find_method_code(cls, "IsCostEnough", 3);
    gm_install_hook(code, (void*)my_IsCostEnough, (void**)&orig_IsCostEnough);
    code = find_method_code(cls, "IsMinCostEnough", 2);
    gm_install_hook(code, (void*)my_IsMinCostEnough, (void**)&orig_IsMinCostEnough);
    code = find_method_code(cls, "IsCostEnoughIncludeUseReadySkill", 4);
    gm_install_hook(code, (void*)my_IsCostEnoughIncludeUseReadySkill, (void**)&orig_IsCostEnoughIncludeUseReadySkill);
    code = find_method_code(cls, "GetSkillTotalCost", 3);
    gm_install_hook(code, (void*)my_GetSkillTotalCost, (void**)&orig_GetSkillTotalCost);
    code = find_method_code(cls, "GetSkillMinCost", 2);
    gm_install_hook(code, (void*)my_GetSkillMinCost, (void**)&orig_GetSkillMinCost);
    code = find_method_code(cls, "GetExtraCostValue", 2);
    gm_install_hook(code, (void*)my_GetExtraCostValue, (void**)&orig_GetExtraCostValue);
  }
  void* dcls = find_class_by_name("MX.Logic.Battles", "DamageCalculator");
  if (dcls) {
    void* code = find_method_code(dcls, "CalcDamagePower", 1);
    gm_install_hook(code, (void*)my_CalcDamagePower, (void**)&orig_CalcDamagePower);
  }
  void* bcls = find_class_by_name("MX.Logic.BattleEntities", "BattleEntity");
  if (bcls) {
    void* code;
    orig_get_HitPoint = (long(*)(void*))find_method_code(bcls, "get_HitPoint", 0);
    orig_get_TacticEntityType = (int(*)(void*))find_method_code(bcls, "get_TacticEntityType", 0);
    orig_get_SquadType = (int(*)(void*))find_method_code(bcls, "get_SquadType", 0);
    code = find_method_code(bcls, "SetHitPoint", 1);
    gm_install_hook(code, (void*)my_SetHitPoint, (void**)&orig_SetHitPoint);
    code = find_method_code(bcls, "set_HitPoint", 1);
    gm_install_hook(code, (void*)my_set_HitPoint, (void**)&orig_set_HitPoint);
    code = find_method_code(bcls, "AddHitPoint", 1);
    gm_install_hook(code, (void*)my_AddHitPoint, (void**)&orig_AddHitPoint);
  }
  hlogf("hooks: %d/%d\n", g_hook_ok, g_hook_total);
}

// ============ 初始化: 等 il2cpp 就绪 ============
static void* init_thread(void*) {
  hlog("init_thread start\n");
  for (int i = 0; i < 600; i++) {
    if (find_base("libil2cpp")) break;
    usleep(500000);
  }
  // 必须等游戏自身把 il2cpp 跑起来（Activity onResume 之后）再调 il2cpp API，否则 il2cpp_domain_get 空指针崩溃
  for (int i = 0; i < 600 && !g_resumed; i++) usleep(100000);
  if (!g_resumed) {
    hlog("init_thread: resume wait timeout, using fallback delay\n");
    sleep(8);
  }
  // 再等游戏加载到标题/大厅：加载期大量 il2cpp 初始化，抢跑容易把它卡死
  sleep(30);
  hlog("init_thread: il2cpp ready, binding\n");
  bind_il2cpp();
  hlog("init_thread: bind done\n");
  {
    FILE* tf = fopen("/data/user/0/com.YostarJP.BlueArchive/files/ba_il2cpp_disc.txt", "r");
    if (tf) { fclose(tf); hlog("init_thread: discovery file exists, skip discover\n"); }
    else { il2cpp_discover(); hlog("init_thread: discover done\n"); }
  }
  install_hooks();
  refresh_flags();
  hlog("init_thread: hooks installed\n");
  return NULL;
}

extern "C" JNIEXPORT void JNICALL
Java_dev_schale_gmtoolkit_NativeModule_nativeOnResume(JNIEnv* env, jclass c) {
  (void)env; (void)c;
  g_resumed = 1;
}

// ============ LSPosed 入口 ============
static void on_module_loaded(const char* name, void* handle) {
  (void)name; (void)handle;
}

extern "C" NativeOnModuleLoaded native_init(const NativeAPIEntries* entries) {
  g_lspHook = entries->hookFunc;
  pthread_t t;
  pthread_create(&t, NULL, init_thread, NULL);
  return on_module_loaded;
}
