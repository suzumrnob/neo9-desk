/* アプリの起動と、動いているかの確かめ、窓のできごと、時計。desk.goose が使う
   cc -sub kidou.c -o /h0/CMDS/kidou */
#include <gfx.h>
#include <os9.h>
#include <stdio.h>
#include <string.h>

/* 命令を 1 行、始めるだけで待たない。始められなければ負の数。
   shell が "命令 &" を始めて先に終わるので、アプリは desk を閉じても残る */
EXPORT("start") int start(const char *s, int n) {
    static char b[1200];
    if (n > 1000) return -1;
    memcpy(b, "-c \"", 4);
    for (int i = 0; i < n; i++) b[4 + i] = s[i] == '"' ? 1 : s[i];      /* 中の引用符は \1 (cmds/shell.c と同じ) */
    memcpy(b + 4 + n, " &\"", 4);
    int st = 0, p = F_Fork("shell", b, n + 7, 0);
    if (p < 0) return p;
    for (;;) { int r = F_Wait(&st); if (r == p || (r < 0 && r != -E_Signal)) break; }
    return 0;
}

/* その名前のプロセスが動いているか */
EXPORT("running") int running(const char *s, int n) {
    static Prdsc d;
    for (int i = 1; i < 64; i++)
        if (F_GPrDsc(i, &d) >= 0 && (d.state == 1 || d.state == 2) && !d.lead && (int)strlen(d.name) == n && !memcmp(d.name, s, n)) return 1;
    return 0;
}

/* その名前のプロセスの数 */
EXPORT("count") int count(const char *s, int n) {
    static Prdsc d;
    int k = 0;
    for (int i = 1; i < 64; i++)
        if (F_GPrDsc(i, &d) >= 0 && (d.state == 1 || d.state == 2) && !d.lead && (int)strlen(d.name) == n && !memcmp(d.name, s, n)) k++;
    return k;
}

/* 画面の広さ (横 + 縦 * 65536)。画面いっぱいの「地」にする。できれば 1、前の neo9 なら 0 */
SYS("F$WinCtl") int F_WinCtl(void *, int op, int a);
EXPORT("screen") int screen(void) { return F_WinCtl(0, 8, 0); }
EXPORT("ground") int ground(int on) { return F_WinCtl(gfx_window(), 20, on); }
EXPORT("drop") void drop(int img) { gfx_drop(img); }

/* 次のできごと。0 なし、1 キー、2 文字、3 押した、4 回した、9 ほか */
static GEvent e;
EXPORT("next") int next(void) {
    if (!gfx_event(&e)) return 0;
    return e.type == EV_KEY ? 1 : e.type == EV_CHAR ? 2 : e.type == EV_DOWN ? 3 : e.type == EV_WHEEL ? 4 : 9;
}
EXPORT("a") int a(void) { return e.a; }
EXPORT("b") int b(void) { return e.b; }
EXPORT("c") int c(void) { return e.c; }

/* 今の時刻。0 月、1 日、2 曜日 (日曜が 0)、3 時、4 分 */
EXPORT("now") int now(int k) {
    Tm t;
    timeof(F_Time(), &t);
    return k == 0 ? t.mo : k == 1 ? t.d : k == 2 ? t.wd : k == 3 ? t.h : t.mi;
}

/* ----- TERM: 命令を 1 行ずつ shell に渡し、出てきた文字を受けとる ----- */
static int tpid, tin = -1, tout[2] = {-1, -1}, tstop;
static char tcwd[256];
static volatile int sig;
static void onsig(int s) { sig = s; }

/* Ctrl+C で desk が終わらないようにする。押されたら 1 */
EXPORT("guard_keys") void guard_keys(void) { F_Icpt(onsig); }
EXPORT("ctrl_c") int ctrl_c(void) { int s = sig; sig = 0; return s != 0; }

EXPORT("run") int run(const char *s, int n) {
    static char b[4200];
    int in[2], keep[3];
    if (tpid || n > 4000) return -1;
    if (tout[0] < 0 && I_Pipe(tout) < 0) return -1;
    if (I_Pipe(in) < 0) return -1;
    memcpy(b, "-c \"", 4);
    for (int i = 0; i < n; i++) b[4 + i] = s[i] == '"' ? 1 : s[i];
    b[4 + n] = '"';
    /* 始める間だけ、入口と出口 (0、1、2) をつなぎかえる */
    fflush(stdout);
    for (int i = 0; i < 3; i++) keep[i] = I_Dup(i);
    for (int i = 0; i < 3; i++) I_Close(i);
    I_Dup(in[0]); I_Dup(tout[1]); I_Dup(tout[1]);
    int p = F_Fork("shell", b, n + 5, 0);
    for (int i = 0; i < 3; i++) I_Close(i);
    for (int i = 0; i < 3; i++) I_Dup(keep[i]);
    for (int i = 0; i < 3; i++) I_Close(keep[i]);
    I_Close(in[0]);
    if (p < 0) { I_Close(in[1]); return p; }
    tin = in[1]; tpid = p; tstop = 0;
    return 0;
}

/* 命令が動いている間は 1。終わったら、その命令が移ったディレクトリーへ desk も移る */
EXPORT("busy") int busy(void) {
    static Prdsc d;
    if (!tpid) return 0;
    int r = F_GPrDsc(tpid, &d);
    if (r >= 0 && (d.state == 1 || d.state == 2)) return 1;
    if (r >= 0 && d.state == 3) { int st; if (d.cwds[0]) I_ChgDir(d.cwds, 1); F_Wait(&st); }
    I_Close(tin); tin = -1; tpid = 0;
    return 0;
}

EXPORT("read") int tread(char *to, int n) {
    int left = 0;
    if (tout[0] < 0) return 0;
    left = I_GetStt(tout[0], SS_Ready, &left);
    return left > 0 ? I_Read(tout[0], to, left < n ? left : n) : 0;
}

EXPORT("send") int tsend(const char *s, int n) { return tin < 0 ? -1 : I_Write(tin, s, n); }

/* 命令と、その子を止める。もう一度呼ぶと、強く止める */
EXPORT("stop") void tstopall(void) {
    static Prdsc d;
    static u8 mine[64];
    if (!tpid) return;
    memset(mine, 0, sizeof mine);
    mine[tpid & 63] = 1;
    for (int k = 0; k < 8; k++)
        for (int i = 1; i < 64; i++)
            if (!mine[i] && F_GPrDsc(i, &d) >= 0 && d.state && d.ppid < 64 && mine[d.ppid]) mine[i] = 1;
    for (int i = 1; i < 64; i++) if (mine[i]) F_Send(i, tstop ? S_Kill : S_Abort);
    tstop = 1;
}

EXPORT("cwd") int cwd(char *to, int n) {
    static Prdsc d;
    F_GPrDsc(F_ID(), &d);
    int k = strlen(d.cwds);
    if (k > n) k = n;
    memcpy(to, d.cwds, k);
    return k;
}
EXPORT("chdir_to") int chdir_to(const char *s, int n) {
    if (n > 250) return -1;
    memcpy(tcwd, s, n); tcwd[n] = 0;
    return I_ChgDir(tcwd, 1);
}

/* 声。音の輪に波形を入れておくと、音のスレッドが読んで鳴らす (並びは neo9 の ring.js と同じ。piano も使っている) */
SYS("F$Audio") int F_Audio(void *);
#define RING 131072
static float wave_ring[RING];
static struct { int rate, ch, cap; float *buf; int rd, wr; } ring = { 48000, 1, RING, wave_ring, 0, 0 };

/* 1 秒に何点の波形が要るか。音を出せなければ 0 */
EXPORT("voice_rate") int voice_rate(void) {
    static int got;
    if (!got) got = F_Audio(&ring);
    return got > 0 ? got : 0;
}

EXPORT("voice") void voice(const float *s, int n) {
    unsigned w = ring.wr;
    if (n > RING) n = RING;
    for (int i = 0; i < n; i++, w++) wave_ring[w & (RING - 1)] = s[i];
    __atomic_store_n(&ring.wr, (int)w, __ATOMIC_SEQ_CST);
}
