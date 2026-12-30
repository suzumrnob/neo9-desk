// desk: neo9 のデスクトップ。アイコンからアプリを始め、フォルダーを見て、ファイルを合うアプリで開く
//
//   cc -sub kidou.c -o /h0/CMDS/kidou
//   cc -sub -DDRAW desktopfly.c -o /h0/CMDS/tobu
//   cc desktopfly.c -o desktopfly
//   goose build desk.goose
//   desk &
//
// アプリの登録は、1 つにつき 1 枚の .desktop ファイル (freedesktop.org の Desktop Entry の書き方)。
//   /h0/PKG/desk/applications   付いているもの
//   /h0/USER/applications       自分で足すもの
import std;
import math;
import os;
import neo9;

extern "kidou" {
    fn start(line: const u8[:]) -> i32;
    fn running(name: const u8[:]) -> i32;
    fn how_many(name: const u8[:]) -> i32 = "count";
    fn screen() -> i32;
    fn ground(on: i32) -> i32;
    fn drop_image(img: i32) = "drop";
    fn next_event() -> i32 = "next";
    fn event_a() -> i32 = "a";
    fn event_b() -> i32 = "b";
    fn event_c() -> i32 = "c";
    fn now(k: i32) -> i32;
    fn guard_keys();
    fn ctrl_c() -> i32;
    fn term_run(line: const u8[:]) -> i32 = "run";
    fn term_busy() -> i32 = "busy";
    fn term_read(to: u8[:]) -> i32 = "read";
    fn term_send(s: const u8[:]) -> i32 = "send";
    fn term_stop() = "stop";
    fn term_cwd(to: u8[:]) -> i32 = "cwd";
    fn chdir_to(path: const u8[:]) -> i32;
    fn voice_rate() -> i32;
    fn voice(samples: const f32[:]);
}

// desktopfly の絵を、壁紙の上に描く絵筆
extern "tobu" {
    fn fly_look() -> i32 = "look";
    fn fly_frame(w: f64, h: f64) = "frame";
}

const VERSION = "0.9";               // neo9.json の version と同じにする
const HOME = "/h0/PKG/desk/";
const MINE = "/h0/USER/applications";
var W = 960.0;                       // 窓の広さ。画面いっぱいのときは、画面に合わせる
var H = 600.0;
const BAR = 48;                      // 下の帯の高さ
const INK = 0x1b1b1f;
const GREY = 0x5f6368;
const BLUE = 0x0067c0;

// ----- 知らせ -----

var saying: u8[>..] = [];
var trouble = false;
var until = 0.0;                     // 知らせを消す時刻

fn say(s: const u8[:], bad: bool) {
    saying.resize(0, 0);
    saying.append(s);
    trouble = bad;
    until = neo9::ms() + (if bad { 15000.0 } else { 4000.0 });
}

// ----- 覚えておくこと (設定と、最近使ったもの) -----

const MEMORY = "/h0/USER/.desk";     // 1 行に 1 つ。 paper=番号  wide=1 (画面いっぱい)  app=アプリの名前  file=ファイルの場所 (新しい順)
const KEEP = 12;                     // 最近使ったものを覚えておく数
var recent: u8[>..] = [];
var paper_kind = 0;
var wide = false;                    // 画面いっぱいに広げて、一番下に敷く

// 書いて、読み返して確かめる
fn write_sure(path: const u8[:], data: const u8[:]) -> bool {
    var back: u8[>..] = [];
    return write_file(path, data) && read_file(path, back) && back[..] == data;
}

fn save_memory() {
    if !write_sure(MEMORY, str("paper=", paper_kind, "\nwide=", if wide { 1 } else { 0 }, "\n", recent)[..]) {
        say("設定と履歴を保存できません。ディスクの空きを確かめてください", true);
    }
}

fn load_memory() {
    var all: u8[>..] = [];
    if !file_exists(MEMORY) || !read_file(MEMORY, all) { return; }
    each_split(all[..], '\n') {
        if starts_with(it, "paper=") { let v, _ = parse_int(it[6..]); paper_kind = min(max(v, 0), 3); }
        else if it == "wide=1" { wide = true; }
        else if starts_with(it, "app=") || starts_with(it, "file=") { format(recent, it, "\n"); }
    };
}

fn used(line: const u8[:]) {
    var fresh = str(line, "\n");
    var n = 1;
    each_split(recent[..], '\n') { if it.len > 0 && it != line && n < KEEP { format(fresh, it, "\n"); n += 1; } };
    recent.resize(0, 0);
    recent.append(fresh[..]);
    save_memory();
}

// ----- アプリの登録 -----

struct App { name: const u8[:], exec: const u8[:], try: const u8[:], mime: const u8[:], words: const u8[:], words_ja: const u8[:], single: bool, show: bool, big: i32, small: i32, busy: bool }
var words: u8[>..] = [];             // 登録ファイルの全文。App の文字列は、この中を指す
var apps: App[>..] = [];
var globs: u8[>..] = [];             // 名前の終わりと種類の対応。1 行に  種類:*.終わり

fn picture(name: const u8[:], size: i64) -> i32 { return neo9::load(str(HOME, "icons/", name, "-", size, ".png")); }

fn read_entries(dir: const u8[:]) {
    var names: u8[>..] = [];
    if !is_dir(dir) || !list_dir(dir, names) { return; }
    each_split(names[..], '\n') {
        if ends_with(it, ".desktop") {
            if !read_file(str(dir, "/", it), words) { say(str("アプリの登録 ", it, " を読めません。", dir, " の中を確かめてください"), true); }
            words.push('\n');
        }
    };
}

fn value(line: const u8[:], key: const u8[:]) -> const u8[:], bool {
    if starts_with(line, key) && line.len > key.len && line[key.len] == '=' { return trim(line[key.len + 1..]), true; }
    return line, false;
}

fn load_apps() {
    read_entries(str(HOME, "applications"));
    read_entries(MINE);
    var inside = false;
    each_split(words[..], '\n') {
        let l = trim(it);
        if l.len > 0 && l[0] == '[' {
            inside = l == "[Desktop Entry]";
            if inside { apps.push(App { name: "", exec: "", try: "", mime: "", words: "", words_ja: "", single: false, show: true, big: 0, small: 0, busy: false }); }
        }
        else if inside && l.len > 0 && l[0] != '#' {
            let i = apps.len - 1;
            let n, is_name = value(l, "Name");
            if is_name && apps[i].name.len == 0 { apps[i].name = n; }
            let j, is_ja = value(l, "Name[ja]");
            if is_ja { apps[i].name = j; }
            let x, is_exec = value(l, "Exec");
            if is_exec { apps[i].exec = x; }
            let t, is_try = value(l, "TryExec");
            if is_try { apps[i].try = t; }
            let m, is_mime = value(l, "MimeType");
            if is_mime { apps[i].mime = m; }
            let k, is_words = value(l, "Keywords");
            if is_words { apps[i].words = k; }
            let kj, is_words_ja = value(l, "Keywords[ja]");
            if is_words_ja { apps[i].words_ja = kj; }
            let c, is_icon = value(l, "Icon");
            if is_icon { apps[i].big = picture(c, 64); apps[i].small = picture(c, 32); }
            if l == "SingleMainWindow=true" { apps[i].single = true; }
            if l == "NoDisplay=true" || l == "Hidden=true" || l == "Terminal=true" { apps[i].show = false; }
        }
    };
}

// desk の窓の中で開くもの。Exec が @ で始まる
const FOLDER = 0;
const TERM = 1;

fn add_inside(name: const u8[:], exec: const u8[:], icon: const u8[:], words: const u8[:]) {
    apps.push(App { name: name, exec: exec, try: "", mime: "", words: words, words_ja: "", single: false, show: true, big: picture(icon, 64), small: picture(icon, 32), busy: false });
}

fn command(line: const u8[:]) -> const u8[:] {
    var n = 0;
    while n < line.len && line[n] != ' ' { n += 1; }
    return line[..n];
}

fn installed(i: i64) -> bool {
    let t = if apps[i].try.len > 0 { apps[i].try } else { command(apps[i].exec) };
    let path: u8[>..] = if t.len > 0 && t[0] == '/' { str(t) } else { str("/h0/CMDS/", t) };
    return file_exists(path[..]);
}

// Exec の %f などを、ファイルの名前に置きかえる
fn command_line(exec: const u8[:], file: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    var i = 0;
    while i < exec.len {
        if exec[i] == '%' && i + 1 < exec.len {
            let c = exec[i + 1];
            if c == '%' { out.push('%'); }
            if (c == 'f' || c == 'F' || c == 'u' || c == 'U') && file.len > 0 { format(out, "\"", file, "\""); }
            i += 2;
        } else { out.push(exec[i]); i += 1; }
    }
    return out;
}

var watching = -1;                   // 始めたばかりで、動きだすのを待っているアプリ
var give_up = 0.0;
var last_app = -1;                   // 最後に始めたアプリと、その時刻
var last_at = 0.0;

fn launch(i: i64, file: const u8[:]) {
    if apps[i].exec == "@files" { toggle(FOLDER); return; }
    if apps[i].exec == "@term" { toggle(TERM); return; }
    if apps[i].exec == "@autostart" { edit_autostart(); return; }
    if apps[i].exec == "@kyu" { start_trip(); return; }
    begin(i, file);
}

// ほかのプログラムとして始める
fn begin(i: i64, file: const u8[:]) {
    let name = str(apps[i].name);
    if !installed(i) {
        say(str(name, " は、まだ入っていません。TERM で  pkg ", command(apps[i].exec), "  と打って入れてください"), true);
        return;
    }
    if watching == i { return; }                  // 続けて押しても、2 つは開かない
    if last_app == i && neo9::ms() < last_at + 1000.0 { return; }     // 2 回続けて押すくせの人のため
    last_app = i;
    last_at = neo9::ms();
    if apps[i].single && running(command(apps[i].exec)) != 0 {
        if file.len > 0 { say(str(name, " は、もう開いています。", name, " の窓を閉じてから、もう一度ファイルを押してください"), true); }
        else { say(str(name, " は、もう開いています。隠れているときは、この窓を動かしてください"), false); }
        return;
    }
    let r = start(command_line(apps[i].exec, file)[..]);
    if r < 0 {
        say(str(name, " を始められません。ほかのアプリを閉じてから、もう一度押してください"), true);
        return;
    }
    say(str(name, " を開いています"), false);
    let line: u8[>..] = if file.len > 0 { str("file=", file) } else { str("app=", name) };
    used(line[..]);
    if apps[i].single { watching = i; give_up = neo9::ms() + 10000.0; }
}

// ----- autostart -----

// デスクトップが開いたときに動く命令。neo9 の /h0/startup と同じ手続きファイルで、shell がそのまま動かす。
// だから atdate も every も、startup と同じに働く
const AUTO = "/h0/USER/autostart";

fn edit_autostart() {
    let i = app_for("text/plain");
    if i < 0 { say("autostart を書くメモ帳がありません。デスクトップを入れ直してください", true); return; }
    if !file_exists(AUTO) {
        let first = str("* autostart : デスクトップが開いたときに、上から順に動く命令\n",
            "* 書き方は neo9 の startup と同じ。行の初めが * ならメモで、動きません\n",
            "* 下の見本は、初めの * を消して保存すると、次に開いたときから動きます\n",
            "* アプリの終わりには & を付けます (付けないと、閉じるまで次の行へ進みません)\n",
            "* 次の goon は、動かない行があっても続ける印です\n",
            "goon\n",
            "*\n",
            "* いつも PIANO を開く\n",
            "*piano &\n",
            "* 12 月 25 日だけ、壁紙の上をサンタが飛ぶ (絵の名前は desktopfly で出ます)\n",
            "*atdate 12/25 desktopfly santa\n",
            "* 開くたびに、次の絵\n",
            "*desktopfly -next\n",
            "* 土曜と日曜だけ\n",
            "*atdate sat,sun piano &\n",
            "* 1 日に 1 回だけ\n",
            "*every day memocho &\n");
        if !write_sure(AUTO, first[..]) { say(str(AUTO, " を作れません。ディスクの空きを確かめてください"), true); return; }
    }
    begin(i, AUTO);
}

// 動かすのは、1 つ目のデスクトップだけ。autostart に desk と書いてあっても、くり返し開かない
fn run_autostart() {
    var again: u8[>..] = [];
    if file_exists(AGAIN) && read_file(AGAIN, again) && again.len > 0 { let _ = write_file(AGAIN, ""); return; }
    if !file_exists(AUTO) || how_many("desk") > 1 { return; }
    var all: u8[>..] = [];
    if !read_file(AUTO, all) { say(str(AUTO, " を読めないので、動かしませんでした"), true); return; }
    var some = false;
    each_split(all[..], '\n') { let l = trim(it); if l.len > 0 && l[0] != '*' { some = true; } };
    if some && start(str("shell ", AUTO)[..]) < 0 { say("autostart を始められません。ほかのアプリを閉じてから、デスクトップを開き直してください", true); }
}

// ----- フォルダー -----

struct Item { from: i64, to: i64, dir: bool, icon: i32, app: i64 }
var place: u8[>..] = [];             // 今見ているフォルダー
var listing: u8[>..] = [];           // 名前の一覧。Item の from と to は、この中の場所
var items: Item[>..] = [];
var scroll = 0;
var looked = 0.0;                    // 最後に中身を見た時刻

fn name_of(i: i64) -> const u8[:] { return listing[items[i].from..items[i].to]; }

// 名前の順。バイトを前から比べる
fn before(a: const u8[:], b: const u8[:]) -> bool {
    for i in min(a.len, b.len) { if a[i] != b[i] { return a[i] < b[i]; } }
    return a.len < b.len;
}

var pic_folder: i32 = 0;
var pic_folder_small: i32 = 0;
var pic_term_small: i32 = 0;
var pic_file: i32 = 0;
var pic_sound: i32 = 0;
var pic_text: i32 = 0;
var pic_image: i32 = 0;

fn lower_ends(s: const u8[:], tail: const u8[:]) -> bool {
    if tail.len > s.len { return false; }
    let from = s.len - tail.len;
    for i in tail.len {
        let c = s[from + i];
        if (if c >= 'A' && c <= 'Z' { c as i64 + 32 } else { c as i64 }) != tail[i] { return false; }
    }
    return true;
}

fn mime_of(name: const u8[:]) -> const u8[:] {
    var found: const u8[:] = "";
    each_split(globs[..], '\n') {
        let at = find(it, ":*");
        if found.len == 0 && at > 0 && it[0] != '#' && lower_ends(name, it[at + 2..]) { found = it[..at]; }
    };
    return found;
}

fn app_for(mime: const u8[:]) -> i64 {
    if mime.len == 0 { return -1; }
    var hit = -1;
    for i in apps.len { if hit < 0 && find(str(";", apps[i].mime, ";")[..], str(";", mime, ";")[..]) >= 0 { hit = i; } }
    return hit;
}

fn look() {
    looked = neo9::ms();
    var fresh: u8[>..] = [];
    if !list_dir(place[..], fresh) {
        say(str(place, " を見られません。上へ戻るボタンを押してください"), true);
        items.resize(0, Item { from: 0, to: 0, dir: false, icon: 0, app: -1 });
        return;
    }
    items.resize(0, Item { from: 0, to: 0, dir: false, icon: 0, app: -1 });
    listing.resize(0, 0);
    listing.append(fresh[..]);
    var at = 0;
    each_split(listing[..], '\n') {
        let from = at;
        at += it.len + 1;
        if it.len > 0 && it[0] != '.' {
            if is_dir(str(place, "/", it)) { items.push(Item { from: from, to: from + it.len, dir: true, icon: pic_folder, app: -1 }); }
            else {
                let m = mime_of(it);
                let pic = if starts_with(m, "audio/") { pic_sound } else if starts_with(m, "image/") { pic_image } else if starts_with(m, "text/") { pic_text } else { pic_file };
                items.push(Item { from: from, to: from + it.len, dir: false, icon: pic, app: app_for(m) });
            }
        }
    };
    sort(items[..]) { a, b => if a.dir != b.dir { a.dir } else { before(listing[a.from..a.to], listing[b.from..b.to]) } };
}

fn go(path: const u8[:]) {
    let to = str(path);
    place.resize(0, 0);
    place.append(to[..]);
    scroll = 0;
    look();
}

fn up() {
    var n = place.len - 1;
    while n > 0 && place[n] != '/' { n -= 1; }
    if n > 0 { go(str(place[..n])[..]); }
}

fn open_item(i: i64) {
    let path = str(place, "/", name_of(i));
    if items[i].dir { go(path[..]); return; }
    if items[i].app < 0 {
        say(str("「", name_of(i), "」を開くアプリが、まだありません。中を見るには、右の「ファイル」のタブを使ってください"), true);
        return;
    }
    if find(path[..], "\"") >= 0 { say(str("「", name_of(i), "」は、名前に \" が入っているので開けません。名前を変えてください"), true); return; }
    launch(items[i].app, path[..]);
}

// ----- マウスとキー -----

var mx = 0;
var my = 0;
var click = false;
var wheel = 0;
var typed: i64[>..] = [];            // このコマで打たれたもの。文字の番号、文字でないキーは 256 + 番号に負の印
var layer = 0;                       // 今描いている層
var aim = 0;                         // マウスの下で、一番手前にある層。押したことは、この層だけが受ける

const ICONS = 1;
const PANEL = 2;                     // FOLDER の面は 2、TERM の面は 3
const TASKBAR = 4;
const SEARCH = 5;
const START = 6;
const MESSAGE = 7;
const ASK = 8;

fn poll() {
    click = false;
    wheel = 0;
    typed.resize(0, 0);
    mx = neo9::mousex();
    my = neo9::mousey();
    loop {
        let t = next_event();
        if t == 0 { break; }
        if t == 1 { typed.push(if event_b() >= 32 { event_b() } else { -event_a() }); }
        if t == 2 { typed.push(event_b()); }
        if t == 3 && event_c() == 1 { click = true; mx = event_a(); my = event_b(); break; }
        if t == 4 { wheel += if event_c() > 0 { 1 } else { -1 }; }
    }
}

fn inside(x: f64, y: f64, w: f64, h: f64) -> bool { return mx >= x && mx < x + w && my >= y && my < y + h; }
fn over(x: f64, y: f64, w: f64, h: f64) -> bool { return layer == aim && inside(x, y, w, h); }

// 文字の番号を UTF-8 で足す
fn add_char(to: u8[>..]&, c: i64) {
    if c < 128 { to.push(c as! u8); }
    else if c < 2048 { to.push((192 + c / 64) as! u8); to.push((128 + c % 64) as! u8); }
    else if c < 65536 { to.push((224 + c / 4096) as! u8); to.push((128 + c / 64 % 64) as! u8); to.push((128 + c % 64) as! u8); }
    else { to.push((240 + c / 262144) as! u8); to.push((128 + c / 4096 % 64) as! u8); to.push((128 + c / 64 % 64) as! u8); to.push((128 + c % 64) as! u8); }
}

// 終わりの 1 文字を消す
fn rub(to: u8[>..]&) {
    var n = to.len;
    if n == 0 { return; }
    n -= 1;
    while n > 0 && to[n] >= 128 && to[n] < 192 { n -= 1; }
    to.resize(n, 0);
}

// ----- 描く道具 -----

fn glass(x: f64, y: f64, w: f64, h: f64, r: f64, c: i32, a: i32) {
    neo9::color(c);
    neo9::alpha(a);
    neo9::round(x, y, w, h, r);
    neo9::alpha(255);
}

// 幅に入る所までの長さ。文字の途中では切らない
fn fits(s: const u8[:], w: f64) -> i64 {
    var good = 0;
    var i = 0;
    while i < s.len {
        i += 1;
        while i < s.len && s[i] >= 128 && s[i] < 192 { i += 1; }
        if neo9::textw(s[..i]) > w { return good; }
        good = i;
    }
    return good;
}

fn label(x: f64, y: f64, w: f64, s: const u8[:]) {
    let n = fits(s, w);
    let t: u8[>..] = if n < s.len { str(s[..fits(s, w - neo9::textw("…"))], "…") } else { str(s) };
    neo9::text(x + (w - neo9::textw(t[..])) / 2.0, y, t[..]);
}

var paper: i32 = 0;                  // 壁紙

// 青、緑、夕焼け、夜
var paper_w = 0.0;
var paper_h = 0.0;

fn make_paper() {
    if paper != 0 && (paper_w != W || paper_h != H) { drop_image(paper); paper = 0; }
    if paper == 0 { paper = neo9::image(W as! i32, H as! i32); paper_w = W; paper_h = H; }
    let big = max(W / 960.0, H / 600.0);
    let k = paper_kind;
    let top: i32[4] = [0xcfe4fa, 0xd9f1e2, 0xfde3cf, 0x1c2440];
    let low: i32[4] = [0x7fb2ea, 0x86c9a4, 0xf0a08a, 0x0d1226];
    let hue = [205.0, 135.0, 350.0, 225.0];
    neo9::target(paper);
    neo9::grad(0.0, 0.0, W, H, top[k], low[k]);
    for i in 7 {
        let bright = if k == 3 { 0.34 + i * 0.05 } else { 0.98 - i * 0.03 };
        neo9::color(neo9::hsv((hue[k] + i * 5.0) as! i64 % 360, 0.42 + i * 0.07, bright));
        neo9::alpha(70);
        neo9::ellipse(W - (340.0 - i * 34.0) * big, H + (90.0 - i * 6.0) * big, (620.0 - i * 62.0) * big, (440.0 - i * 44.0) * big);
    }
    neo9::alpha(255);
    neo9::target(0);
}
// ----- 知らせの箱 -----

fn message_height() -> f64 {
    neo9::font(15.0, 0);
    var lines = 0;
    var from = 0;
    while from < saying.len { from += max(fits(saying[from..], 350.0), 1); lines += 1; }
    return 28.0 + lines * 22.0;
}

// スタートや検索を開いている間は、重ならないように上に出す
fn message_top(h: f64) -> f64 { return if starting || searching { 14.0 } else { H - BAR - h - 12.0 }; }

fn draw_message() {
    if saying.len == 0 { return; }
    let w = 400.0;
    let h = message_height();
    let x = W - w - 14.0;
    let y = message_top(h);
    glass(x + 2.0, y + 4.0, w, h, 8.0, 0x000000, 40);
    glass(x, y, w, h, 8.0, 0xfbfbfd, 250);
    neo9::color(if trouble { 0xc42b1c } else { BLUE });
    neo9::round(x + 12.0, y + 14.0, 4.0, h - 28.0, 2.0);
    neo9::color(INK);
    var from = 0;
    var line = y + 14.0;
    while from < saying.len {
        let n = max(fits(saying[from..], 350.0), 1);
        neo9::text(x + 28.0, line, saying[from..from + n]);
        from += n;
        line += 22.0;
    }
    if over(x, y, w, h) && click { saying.resize(0, 0); }
}

// ----- 窓の中の面 (ファイルと TERM) -----

const PW = 700.0;
const PH = 484.0;
var pan_x: f64[2] = [214.0, 236.0];
var pan_y: f64[2] = [20.0, 48.0];
var pan_open: bool[2] = [false, false];
var front = FOLDER;
var dragging = -1;
var grab_x = 0.0;
var grab_y = 0.0;

fn toggle(p: i64) {
    if pan_open[p] && front == p { pan_open[p] = false; front = 1 - p; return; }
    pan_open[p] = true;
    front = p;
    if p == FOLDER { look(); }
}

// 面の地と題の帯。閉じたら false
fn panel(p: i64, title: const u8[:], pic: i32, back: i32, ink: i32) -> bool {
    let x = pan_x[p];
    let y = pan_y[p];
    for i in 4 { glass(x - 4.0 + i, y - 1.0 + i, PW + 8.0 - i * 2.0, PH + 9.0 - i * 2.0, 12.0, 0x000000, 14); }
    glass(x, y, PW, PH, 9.0, back, 255);
    neo9::sprite(pic, x + 26.0, y + 20.0, 0.7, 0.0);
    neo9::font(15.0, 0);
    neo9::color(ink);
    neo9::text(x + 46.0, y + 11.0, title);
    let hot = over(x + PW - 48.0, y, 48.0, 36.0);
    if hot { glass(x + PW - 48.0, y, 48.0, 36.0, 8.0, 0xc42b1c, 255); }
    neo9::color(if hot { 0xffffff } else { ink });
    neo9::pen(1.4);
    neo9::line(x + PW - 29.0, y + 13.0, x + PW - 19.0, y + 23.0);
    neo9::line(x + PW - 19.0, y + 13.0, x + PW - 29.0, y + 23.0);
    if hot && click { pan_open[p] = false; front = 1 - p; return false; }
    if over(x, y, PW, PH) && click { front = p; }
    if over(x, y, PW - 48.0, 38.0) && click { dragging = p; grab_x = mx - x; grab_y = my - y; }
    return true;
}

// ----- ファイルの面 -----

const CW = 110.0;                    // 1 つのファイルの幅と高さ
const CH = 96.0;
const COLS = 6;
const ROWS = 4;

fn draw_folder() {
    if neo9::ms() - looked > 1500.0 { look(); }
    if !panel(FOLDER, "ファイル", pic_folder_small, 0xf3f6fb, INK) { return; }
    let x0 = pan_x[FOLDER];
    let y0 = pan_y[FOLDER];
    let top = place[..] == "/h0";
    let back = over(x0 + 12.0, y0 + 40.0, 36.0, 32.0) && !top;
    if back { glass(x0 + 12.0, y0 + 40.0, 36.0, 32.0, 6.0, 0xdfe7f2, 255); }
    neo9::color(if top { 0xb5bac2 } else { INK });
    neo9::pen(1.8);
    neo9::line(x0 + 30.0, y0 + 49.0, x0 + 30.0, y0 + 64.0);
    neo9::line(x0 + 30.0, y0 + 49.0, x0 + 23.5, y0 + 55.5);
    neo9::line(x0 + 30.0, y0 + 49.0, x0 + 36.5, y0 + 55.5);
    glass(x0 + 56.0, y0 + 40.0, PW - 70.0, 32.0, 6.0, 0xffffff, 255);
    neo9::color(INK);
    neo9::font(15.0, 0);
    neo9::text(x0 + 68.0, y0 + 48.0, place[..]);
    glass(x0 + 8.0, y0 + 80.0, PW - 16.0, PH - 88.0, 7.0, 0xffffff, 255);
    if back && click { up(); return; }

    let rows = (items.len + COLS - 1) / COLS;
    if over(x0, y0, PW, PH) { scroll += wheel; }
    scroll = min(max(scroll, 0), max(rows - ROWS, 0));
    var want = -1;
    if items.len == 0 {
        neo9::color(GREY);
        neo9::text(x0 + 28.0, y0 + 102.0, "このフォルダーは空です");
    }
    for r in ROWS {
        for c in COLS {
            let i = (scroll + r) * COLS + c;
            if i < items.len {
                let x = x0 + 14.0 + c * CW;
                let y = y0 + 85.0 + r * CH;
                if over(x, y, CW, CH) {
                    glass(x + 2.0, y + 1.0, CW - 4.0, CH - 3.0, 6.0, 0xe5f0fb, 255);
                    if click { want = i; }
                }
                neo9::draw(items[i].icon, x + (CW - 64.0) / 2.0, y + 4.0);
                neo9::font(14.0, 0);
                neo9::color(INK);
                label(x + 5.0, y + 71.0, CW - 10.0, name_of(i));
            }
        }
    }
    if rows > ROWS {                 // 続きがある印
        let all = ROWS * CH;
        neo9::color(0xb5bac2);
        neo9::round(x0 + PW - 17.0, y0 + 86.0 + all * scroll / rows, 4.0, all * ROWS / rows, 2.0);
    }
    if want >= 0 { open_item(want); }
}

// ----- TERM の面 -----

const TROWS = 21;
const TCOLS = 82;                    // 半角で数えた横の文字数
struct Row { from: i64, to: i64 }
var log: u8[>..] = [];               // 出てきた文字
var rows: Row[>..] = [];             // log を画面の幅で折り返した行
var input: u8[>..] = [];             // 打っている途中の命令
var history: u8[>..] = [];           // 前に打った命令。1 行に 1 つ
var recall = 0;                      // 何個前の命令を出しているか
var tback = 0;                       // 何行さかのぼって見ているか
var working = false;                 // 命令が動いている
var escape = 0;                      // 色などの印を読み飛ばしている途中
var here: u8[>..] = [];              // TERM の今のディレクトリー

fn where_am_i() {
    var b: u8[256] = [0; 256];
    let n = term_cwd(b[..]);
    here.resize(0, 0);
    here.append(b[..n]);
}

fn put(s: const u8[:]) {
    for c in s {
        if escape == 1 { escape = if c == '[' { 2 } else { 0 }; }
        else if escape == 2 { if c >= '@' && c <= '~' { escape = 0; } }
        else if c == 27 { escape = 1; }
        else if c == 13 {                                 // 行の頭へ戻る。進み具合の表示を上書きする
            escape = 3;
        }
        else {
            if escape == 3 {
                escape = 0;
                if c != 10 { while log.len > 0 && log[log.len - 1] != 10 { log.resize(log.len - 1, 0); } }
            }
            if c == 8 { rub(log); }
            else if c == 9 { log.append("    "); }
            else if c == 10 || c >= 32 { log.push(c); }
        }
    }
    if log.len > 60000 {                                  // 古いものから捨てる
        var cut = log.len - 40000;
        while cut < log.len && log[cut] != 10 { cut += 1; }
        let rest = str(log[cut..]);
        log.resize(0, 0);
        log.append(rest[..]);
    }
    wrap();
}

fn wrap() {
    rows.resize(0, Row { from: 0, to: 0 });
    var from = 0;
    var wide = 0;
    var i = 0;
    while i < log.len {
        let c = log[i];
        var n = 1;
        while i + n < log.len && log[i + n] >= 128 && log[i + n] < 192 { n += 1; }
        if c == 10 { rows.push(Row { from: from, to: i }); from = i + 1; wide = 0; }
        else {
            let w = if n > 2 { 2 } else { 1 };
            if wide + w > TCOLS { rows.push(Row { from: from, to: i }); from = i; wide = 0; }
            wide += w;
        }
        i += n;
    }
    if from < log.len { rows.push(Row { from: from, to: log.len }); }
}

fn remember(s: const u8[:]) { if s.len > 0 { format(history, s, "\n"); } recall = 0; }

// k 個前の命令。なければ空
fn past(k: i64) -> const u8[:] {
    var end = history.len;
    for i in k {
        if end <= 0 { return ""; }
        var from = end - 1;
        while from > 0 && history[from - 1] != 10 { from -= 1; }
        if i == k - 1 { return history[from..end - 1]; }
        end = from;
    }
    return "";
}

fn enter_line() {
    let line = str(input[..]);
    input.resize(0, 0);
    tback = 0;
    if working {
        put(str(line, "\n")[..]);
        let _ = term_send(str(line, "\n")[..]);
        return;
    }
    if log.len > 0 && log[log.len - 1] != 10 { put("\n"); }
    put(str("neo9:", here, "$ ", line, "\n")[..]);
    let t = trim(line[..]);
    remember(t);
    if t.len == 0 { return; }
    if t == "exit" || t == "logout" { pan_open[TERM] = false; front = FOLDER; return; }
    if t == "clear" || t == "cls" { log.resize(0, 0); wrap(); return; }
    let r = term_run(t);
    if r < 0 { put("命令を始められません。ほかのアプリを閉じてから、もう一度打ってください\n"); return; }
    working = true;
}

fn term_keys() {
    for k in typed {
        if k >= 32 { add_char(input, k); tback = 0; }
        else if k == -13 { enter_line(); }
        else if k == -8 { rub(input); }
        else if k == -38 || k == -40 {
            recall = max(recall + (if k == -38 { 1 } else { -1 }), 0);
            if recall > 0 && past(recall).len == 0 { recall -= 1; }
            let old = str(past(recall));
            input.resize(0, 0);
            input.append(old[..]);
        }
        else if k == -33 { tback += TROWS - 2; }
        else if k == -34 { tback = max(tback - TROWS + 2, 0); }
    }
}

// 命令が出した文字を受けとる。面を閉じていても続ける
fn term_work() {
    var b: u8[4096] = [0; 4096];
    let was = working;
    let now_busy = term_busy() != 0;
    for _ in 8 {
        let n = term_read(b[..]);
        if n <= 0 { break; }
        put(b[..n]);
    }
    if was && !now_busy { working = false; where_am_i(); }
    if ctrl_c() != 0 {
        if working { put("^C\n"); term_stop(); }
        else { input.resize(0, 0); }
    }
}

fn draw_term() {
    if !panel(TERM, "TERM", pic_term_small, 0x141a2c, 0xe8ecf6) { return; }
    let x = pan_x[TERM] + 14.0;
    let y = pan_y[TERM] + 42.0;
    neo9::font(14.0, 4);
    if over(pan_x[TERM], pan_y[TERM], PW, PH) { tback -= wheel * 3; }
    let lines = rows.len + 1;
    tback = min(max(tback, 0), max(lines - TROWS, 0));
    let first = max(lines - TROWS - tback, 0);
    neo9::color(0xdfe5f5);
    for r in TROWS {
        let i = first + r;
        if i < rows.len { neo9::text(x, y + r * 20.0, log[rows[i].from..rows[i].to]); }
        if i == rows.len {           // 打つ行
            let ready = str("neo9:", here, "$ ");
            var at = x;
            if !working { neo9::color(0x5fc6d8); neo9::text(x, y + r * 20.0, ready[..]); at += neo9::textw(ready[..]); }
            neo9::color(0xffffff);
            // 長いときは、終わりのほうを見せる
            var from = 0;
            while from < input.len && neo9::textw(input[from..]) > x + PW - 44.0 - at {
                from += 1;
                while from < input.len && input[from] >= 128 && input[from] < 192 { from += 1; }
            }
            neo9::text(at, y + r * 20.0, input[from..]);
            if front == TERM && !searching && (neo9::ms() as! i64 / 500) % 2 == 0 {
                neo9::color(0xff8a4c);
                neo9::bar(at + neo9::textw(input[from..]) + 1.0, y + r * 20.0, 8.0, 17.0);
            }
        }
    }
    if working {
        let bx = pan_x[TERM] + PW - 122.0;
        let by = pan_y[TERM] + 5.0;
        let hot = over(bx, by, 66.0, 26.0);
        glass(bx, by, 66.0, 26.0, 5.0, if hot { 0xa23b3b } else { 0x3a4260 }, 255);
        neo9::font(13.0, 0);
        neo9::color(0xffffff);
        neo9::text(bx + 14.0, by + 6.0, "止める");
        if hot && click { dragging = -1; put("^C\n"); term_stop(); }
    }
}

// アプリの小さい絵。32 の絵がないときは、64 の絵を縮めて出す
fn draw_small(i: i64, x: f64, y: f64, size: f64) {
    if apps[i].small > 0 { neo9::sprite(apps[i].small, x, y, size, 0.0); }
    else { neo9::sprite(apps[i].big, x, y, size / 2.0, 0.0); }
}

// ----- 検索 -----

const APP = 0;
const FILE = 1;
const COMMAND = 2;
struct Hit { kind: i64, app: i64, from: i64, to: i64 }
var searching = false;
var query: u8[>..] = [];
var hits: Hit[>..] = [];
var chosen = 0;
var commands: u8[>..] = [];          // neo9 の命令の名前
var mine: u8[>..] = [];              // /h0/USER のファイル

fn has(s: const u8[:], w: const u8[:]) -> bool {
    if w.len == 0 { return true; }
    for i in max(s.len - w.len + 1, 0) { if lower_ends(s[..i + w.len], w) { return true; } }
    return false;
}

fn search() {
    var q = str(trim(query[..]));
    to_lower(q[..]);
    hits.resize(0, Hit { kind: 0, app: 0, from: 0, to: 0 });
    for i in apps.len {
        if apps[i].show && (has(apps[i].name, q[..]) || has(apps[i].exec, q[..]) || has(apps[i].words, q[..]) || has(apps[i].words_ja, q[..])) {
            hits.push(Hit { kind: APP, app: i, from: 0, to: 0 });
        }
    }
    if q.len > 0 {
        var at = 0;
        each_split(mine[..], '\n') {
            if it.len > 0 && it[0] != '.' && hits.len < 6 && has(it, q[..]) { hits.push(Hit { kind: FILE, app: 0, from: at, to: at + it.len }); }
            at += it.len + 1;
        };
        at = 0;
        each_split(commands[..], '\n') {
            if it.len > 0 && hits.len < 8 && has(it, q[..]) { hits.push(Hit { kind: COMMAND, app: 0, from: at, to: at + it.len }); }
            at += it.len + 1;
        };
    }
    if hits.len > 8 { hits.resize(8, Hit { kind: 0, app: 0, from: 0, to: 0 }); }
    chosen = min(chosen, max(hits.len - 1, 0));
}

fn open_search() {
    searching = true;
    chosen = 0;
    query.resize(0, 0);
    commands.resize(0, 0);
    mine.resize(0, 0);
    let _ = list_dir("/h0/CMDS", commands);
    let _ = list_dir("/h0/USER", mine);
    search();
}

fn take(i: i64) {
    let h = hits[i];
    searching = false;
    if h.kind == APP { launch_or_show(h.app); }
    else if h.kind == COMMAND {
        let name = str(commands[h.from..h.to]);
        if !pan_open[TERM] || front != TERM { toggle(TERM); }
        input.resize(0, 0);
        format(input, name, " ");
    }
    else {
        let name = str(mine[h.from..h.to]);
        if is_dir(str("/h0/USER/", name)) { go(str("/h0/USER/", name)[..]); if !pan_open[FOLDER] || front != FOLDER { toggle(FOLDER); } return; }
        go("/h0/USER");
        for k in items.len { if name_of(k) == name[..] { open_item(k); return; } }
    }
}

// 検索では、開いている面をもう一度選んでも閉じない
fn launch_or_show(i: i64) {
    if apps[i].exec == "@files" && pan_open[FOLDER] { front = FOLDER; return; }
    if apps[i].exec == "@term" && pan_open[TERM] { front = TERM; return; }
    launch(i, "");
}

fn search_keys() {
    for k in typed {
        if k >= 32 { add_char(query, k); chosen = 0; search(); }
        else if k == -8 { rub(query); search(); }
        else if k == -27 { searching = false; }
        else if k == -38 { chosen = max(chosen - 1, 0); }
        else if k == -40 { chosen = min(chosen + 1, max(hits.len - 1, 0)); }
        else if k == -13 && hits.len > 0 { take(chosen); return; }
    }
}

const SW = 440.0;
fn search_height() -> f64 { return 34.0 + max(hits.len, 1) * 46.0 + 10.0; }

fn draw_search() {
    let h = search_height();
    let x = (W - SW) / 2.0;
    let y = H - BAR - h - 10.0;
    for i in 4 { glass(x - 4.0 + i, y - 1.0 + i, SW + 8.0 - i * 2.0, h + 9.0 - i * 2.0, 12.0, 0x000000, 14); }
    glass(x, y, SW, h, 10.0, 0xf6f8fc, 252);
    neo9::font(13.0, 0);
    neo9::color(GREY);
    if hits.len == 0 {
        neo9::text(x + 18.0, y + 10.0, "見つかりません");
        neo9::font(15.0, 0);
        neo9::text(x + 18.0, y + 44.0, "短い言葉に変えて、もう一度打ってください");
        return;
    }
    neo9::text(x + 18.0, y + 10.0, if query.len == 0 { "アプリ" } else { "見つかったもの    ↑ ↓ で選び、Enter で開く" });
    var want = -1;
    for i in hits.len {
        let yy = y + 32.0 + i * 46.0;
        let hot = over(x + 8.0, yy, SW - 16.0, 44.0);
        if hot || i == chosen { glass(x + 8.0, yy, SW - 16.0, 44.0, 6.0, if i == chosen { 0xdcebfb } else { 0xe9eff7 }, 255); }
        let hit = hits[i];
        if hit.kind == APP { draw_small(hit.app, x + 32.0, yy + 22.0, 0.9); }
        else if hit.kind == COMMAND { neo9::sprite(pic_term_small, x + 32.0, yy + 22.0, 0.9, 0.0); }
        else { neo9::sprite(pic_file, x + 32.0, yy + 22.0, 0.45, 0.0); }
        neo9::color(INK);
        neo9::font(16.0, 0);
        let name: u8[>..] = if hit.kind == APP { str(apps[hit.app].name) } else if hit.kind == COMMAND { str(commands[hit.from..hit.to]) } else { str(mine[hit.from..hit.to]) };
        neo9::text(x + 58.0, yy + 12.0, name[..fits(name[..], 250.0)]);
        neo9::font(13.0, 0);
        neo9::color(GREY);
        let kind = if hit.kind == APP { "アプリ" } else if hit.kind == COMMAND { "命令 (TERM)" } else { "ファイル" };
        neo9::text(x + SW - 24.0 - neo9::textw(kind), yy + 14.0, kind);
        if hot && click { want = i; }
    }
    if want >= 0 { take(want); }
}

// ----- スタート -----

const MW = 460.0;
const MH = 470.0;
var starting = false;                // スタートを開いている
var setting = false;                 // その中の、設定の画面
const BOOT = "/h0/startup";

var picked = -1;                     // 矢印キーで選んだもの。アプリ、最近使ったものの順の番号。-1 はなし
var app_row = 0;                     // アプリと、最近使ったものの、上に隠れている行の数
var recent_row = 0;

fn open_start() { starting = true; setting = false; searching = false; picked = -1; app_row = 0; recent_row = 0; }

// /h0/startup に「desk &」の行があるか
fn boots() -> bool {
    var all: u8[>..] = [];
    if !file_exists(BOOT) || !read_file(BOOT, all) { return false; }
    var found = false;
    each_split(all[..], '\n') { if trim(it) == "desk &" { found = true; } };
    return found;
}

// その行だけを足す、消す。ほかの行は変えない
fn set_boot(on: bool) {
    var all: u8[>..] = [];
    if file_exists(BOOT) && !read_file(BOOT, all) { say("/h0/startup を読めないので、変えずにおきました", true); return; }
    var out: u8[>..] = [];
    var rest = all.len;
    each_split(all[..], '\n') {
        rest -= it.len + 1;
        if trim(it) != "desk &" && (it.len > 0 || rest > 0) { format(out, it, "\n"); }
    };
    if on { out.append("desk &\n"); }
    if write_sure(BOOT, out[..]) { say(if on { "次に neo9 を開いたときから、デスクトップも開きます" } else { "自動で開くのを、やめました" }, false); }
    else { say("/h0/startup に書けません。ディスクの空きを確かめてください", true); }
}

var boot_on = false;

fn menu_button(x: f64, y: f64, w: f64, name: const u8[:]) -> bool {
    let hot = over(x, y, w, 34.0);
    glass(x, y, w, 34.0, 6.0, if hot { 0xdcebfb } else { 0xe6ebf3 }, 255);
    neo9::font(14.0, 0);
    neo9::color(INK);
    neo9::text(x + (w - neo9::textw(name)) / 2.0, y + 9.0, name);
    return hot && click;
}

fn heading(x: f64, y: f64, s: const u8[:]) { neo9::font(14.0, 1); neo9::color(INK); neo9::text(x, y, s); }

// 前に使ったものを、もう一度開く
fn reopen(line: const u8[:]) {
    if starts_with(line, "app=") {
        for i in apps.len { if apps[i].name == line[4..] { launch(i, ""); return; } }
        say(str(line[4..], " の登録がありません。アプリを入れ直してください"), true);
        return;
    }
    let path = str(line[5..]);
    if !file_exists(path[..]) { say(str(path, " がありません。名前を変えたか、消したようです。「ファイル」で探してください"), true); return; }
    let a = app_for(mime_of(path[..]));
    if a < 0 { say(str(path, " を開くアプリが、まだありません"), true); return; }
    launch(a, path[..]);
}

fn draw_start() {
    let x = (W - MW) / 2.0;
    let y = H - BAR - MH - 10.0;
    for i in 4 { glass(x - 4.0 + i, y - 1.0 + i, MW + 8.0 - i * 2.0, MH + 9.0 - i * 2.0, 12.0, 0x000000, 14); }
    glass(x, y, MW, MH, 10.0, 0xf6f8fc, 252);
    if setting { draw_setting(x, y); } else { draw_menu(x, y); }
}

fn count_apps() -> i64 {
    var n = 0;
    for i in apps.len { if apps[i].show { n += 1; } }
    return n;
}

// スタートの k 番目のアプリ
fn app_at(k: i64) -> i64 {
    var n = 0;
    for i in apps.len { if apps[i].show { if n == k { return i; } n += 1; } }
    return -1;
}

fn count_recent() -> i64 {
    var n = 0;
    each_split(recent[..], '\n') { if it.len > 0 { n += 1; } };
    return n;
}

fn recent_at(k: i64) -> u8[>..] {
    var out: u8[>..] = [];
    var n = 0;
    each_split(recent[..], '\n') { if it.len > 0 { if n == k { out.append(it); } n += 1; } };
    return out;
}

// 最近使ったものから 1 つだけ外す。ファイルは消さない
fn forget(k: i64) {
    let gone = recent_at(k);
    var rest: u8[>..] = [];
    each_split(recent[..], '\n') { if it.len > 0 && it != gone[..] { format(rest, it, "\n"); } };
    recent.resize(0, 0);
    recent.append(rest[..]);
    save_memory();
}

fn app_rows() -> i64 { return if count_apps() > 4 { 2 } else { 1 }; }
fn recent_rows() -> i64 { return if count_apps() > 4 { 3 } else { 5 }; }

fn open_picked(k: i64) {
    let a = count_apps();
    starting = false;
    if k < a { launch_or_show(app_at(k)); return; }
    let line = recent_at(k - a);
    reopen(line[..]);
}

// 矢印で選び、Enter で開く。Delete は、最近使ったものから外す
fn start_keys() {
    let a = count_apps();
    for k in typed {
        let all = a + count_recent();
        if k == -27 { starting = false; }
        else if setting || all == 0 { continue; }
        else if k == -13 && picked >= 0 { open_picked(picked); return; }
        else if k == -46 && picked >= a { forget(picked - a); picked = min(picked, all - 2); }
        else if k <= -37 && k >= -40 {
            if picked < 0 { picked = 0; }
            else if k == -37 { picked = max(picked - 1, 0); }
            else if k == -39 { picked = min(picked + 1, all - 1); }
            else if k == -38 { picked = if picked > a { picked - 1 } else if picked == a { max((a - 1) / 4 * 4, 0) } else if picked >= 4 { picked - 4 } else { picked }; }
            else if picked >= a { picked = min(picked + 1, all - 1); }
            else if picked / 4 < (a - 1) / 4 { picked = min(picked + 4, a - 1); }
            else { picked = min(a, all - 1); }
            // 選んだものが見える所まで送る
            if picked < a { app_row = min(max(app_row, picked / 4 - app_rows() + 1), picked / 4); }
            else { recent_row = min(max(recent_row, picked - a - recent_rows() + 1), picked - a); }
        }
    }
}

// 続きがあるときの、右の細い棒
fn draw_rail(x: f64, y: f64, h: f64, from: i64, room: i64, all: i64) {
    if all <= room { return; }
    neo9::color(0xdde3ec);
    neo9::round(x, y, 4.0, h, 2.0);
    neo9::color(0x9aa7b8);
    neo9::round(x, y + h * from / all, 4.0, h * room / all, 2.0);
}

fn draw_menu(x: f64, y: f64) {
    heading(x + 24.0, y + 18.0, "アプリ");
    let a = count_apps();
    let rows = app_rows();
    let lines = (a + 3) / 4;
    let ry = y + 50.0 + rows * 84.0;
    if over(x, y, MW, ry - y) { app_row += wheel; }
    app_row = min(max(app_row, 0), max(lines - rows, 0));
    var want = -1;
    for n in min(rows * 4, a - app_row * 4) {
        let k = app_row * 4 + n;
        let i = app_at(k);
        let ax = x + 14.0 + (n % 4) * 106.0;
        let ay = y + 40.0 + (n / 4) * 84.0;
        let hot = over(ax, ay, 104.0, 82.0);
        if hot || k == picked { glass(ax, ay, 104.0, 82.0, 6.0, if k == picked { 0xcfe3f9 } else { 0xe5f0fb }, 255); }
        if hot && click { want = k; }
        neo9::sprite(apps[i].big, ax + 52.0, ay + 30.0, 0.68, 0.0);
        neo9::font(13.0, 0);
        neo9::color(INK);
        label(ax + 4.0, ay + 58.0, 96.0, apps[i].name);
    }
    draw_rail(x + MW - 14.0, y + 44.0, rows * 84.0 - 8.0, app_row, rows, lines);

    heading(x + 24.0, ry, "最近使ったもの");
    let all = count_recent();
    let room = recent_rows();
    if over(x, ry, MW, y + MH - 53.0 - ry) { recent_row += wheel; }
    recent_row = min(max(recent_row, 0), max(all - room, 0));
    var gone = -1;
    for n in min(room, all - recent_row) {
        let k = recent_row + n;
        let line = recent_at(k);
        let is_app = starts_with(line[..], "app=");
        let ly = ry + 24.0 + n * 44.0;
        let hot = over(x + 16.0, ly, MW - 36.0, 42.0);
        let lit = a + k == picked;
        if hot || lit { glass(x + 16.0, ly, MW - 36.0, 42.0, 6.0, if lit { 0xcfe3f9 } else { 0xe5f0fb }, 255); }
        var pic = pic_file;
        if is_app { for i in apps.len { if apps[i].name == line[4..] { pic = apps[i].big; } } }
        else {
            let m = mime_of(line[..]);
            if starts_with(m, "audio/") { pic = pic_sound; } else if starts_with(m, "image/") { pic = pic_image; } else if starts_with(m, "text/") { pic = pic_text; }
        }
        neo9::sprite(pic, x + 42.0, ly + 21.0, 0.45, 0.0);
        // ファイルは、名前と、ある場所を分けて出す
        var cut = line.len;
        if !is_app { while cut > 5 && line[cut - 1] != '/' { cut -= 1; } }
        let name: u8[>..] = if is_app { str(line[4..]) } else { str(line[cut..]) };
        let side: u8[>..] = if is_app { str("アプリ") } else { str(line[5..max(cut - 1, 5)]) };
        neo9::font(15.0, 0);
        neo9::color(INK);
        neo9::text(x + 66.0, ly + 12.0, name[..fits(name[..], 220.0)]);
        neo9::font(13.0, 0);
        neo9::color(GREY);
        let w = fits(side[..], 110.0);
        neo9::text(x + MW - 56.0 - neo9::textw(side[..w]), ly + 14.0, side[..w]);
        // 右の × は、これだけを外す
        let cross = over(x + MW - 50.0, ly + 7.0, 28.0, 28.0);
        if hot || lit {
            if cross { glass(x + MW - 50.0, ly + 7.0, 28.0, 28.0, 5.0, 0xffffff, 255); }
            neo9::color(GREY);
            neo9::pen(1.5);
            neo9::line(x + MW - 40.0, ly + 17.0, x + MW - 32.0, ly + 25.0);
            neo9::line(x + MW - 32.0, ly + 17.0, x + MW - 40.0, ly + 25.0);
        }
        if hot && click { if cross { gone = k; } else { want = a + k; } }
    }
    draw_rail(x + MW - 14.0, ry + 26.0, room * 44.0 - 6.0, recent_row, room, all);
    if all == 0 { neo9::font(14.0, 0); neo9::color(GREY); neo9::text(x + 24.0, ry + 30.0, "まだありません。開いたアプリとファイルが、ここに並びます"); }
    neo9::color(0xdde3ec);
    neo9::bar(x + 1.0, y + MH - 53.0, MW - 2.0, 1.0);
    if menu_button(x + 20.0, y + MH - 44.0, 96.0, "設定") { setting = true; boot_on = boots(); click = false; }
    if menu_button(x + MW - 196.0, y + MH - 44.0, 176.0, "デスクトップを閉じる") { save_memory(); neo9::close(); exit(0); }
    if gone >= 0 { forget(gone); picked = -1; }
    if want >= 0 { open_picked(want); }
}

var reshape = false;                 // このコマを描き終えたら、広さを変える

// 窓を開く。画面いっぱいのときは、画面と同じ形の窓にして、一番下に敷く
fn open_window() -> bool {
    W = 960.0;
    H = 600.0;
    if wide {
        let s = screen();
        let sw = (s & 65535) as f64;
        let sh = (s >> 16) as f64;
        if sw > 0.0 && sh > 0.0 {
            H = min(max(sh / 1.25, 600.0), 900.0) as! i64;
            W = min(max(H * sw / sh, 800.0), 1920.0) as! i64;
        }
    }
    let title: u8[>..] = str("neo9 デスクトップ ", VERSION);
    if !neo9::open(title[..], W as! i32, H as! i32) { return false; }
    if wide && ground(1) != 1 {
        neo9::close();
        wide = false;
        W = 960.0;
        H = 600.0;
        say("この neo9 では、画面いっぱいに広げられません。neo9 のページを開き直して、新しくしてください", true);
        return neo9::open(title[..], 960, 600);
    }
    return true;
}

// 広さを変える。窓を開き直すだけで、動いているアプリと TERM はそのまま
fn change_shape() {
    reshape = false;
    wide = !wide;
    let want = wide;
    neo9::close();
    if !open_window() { print("窓を開けません。もう一度 desk と打ってください"); exit(1); }
    make_paper();
    for p in 2 {
        pan_x[p] = min(max(pan_x[p], 60.0 - PW), W - 60.0);
        pan_y[p] = min(max(pan_y[p], 0.0), H - BAR - 38.0);
    }
    if wide == want { save_memory(); }
}

fn draw_setting(x: f64, y: f64) {
    if menu_button(x + 18.0, y + 14.0, 76.0, "← 戻る") { setting = false; click = false; }
    neo9::font(18.0, 1);
    neo9::color(INK);
    neo9::text(x + 112.0, y + 20.0, "設定");
    neo9::font(14.0, 0);
    neo9::color(GREY);
    let ver: u8[>..] = str("neo9 デスクトップ ", VERSION);
    neo9::text(x + MW - 24.0 - neo9::textw(ver[..]), y + 23.0, ver[..]);
    heading(x + 24.0, y + 74.0, "壁紙");
    let names = ["青", "緑", "夕焼け", "夜"];
    let inks: i32[4] = [0x5f9de6, 0x5fb888, 0xf09a80, 0x222b4e];
    for i in 4 {
        let bx = x + 24.0 + i * 104.0;
        let by = y + 100.0;
        if i == paper_kind { glass(bx - 3.0, by - 3.0, 102.0, 62.0, 9.0, BLUE, 255); glass(bx - 1.0, by - 1.0, 98.0, 58.0, 7.0, 0xffffff, 255); }
        glass(bx, by, 96.0, 56.0, 7.0, inks[i], 255);
        neo9::font(14.0, 0);
        neo9::color(INK);
        label(bx, by + 64.0, 96.0, names[i]);
        if over(bx, by, 96.0, 84.0) && click && i != paper_kind { paper_kind = i; make_paper(); save_memory(); }
    }
    heading(x + 24.0, y + 210.0, "neo9 を開いたとき");
    neo9::font(15.0, 0);
    neo9::text(x + 24.0, y + 242.0, "デスクトップも自動で開く");
    let sx = x + MW - 84.0;
    glass(sx, y + 238.0, 48.0, 26.0, 13.0, if boot_on { BLUE } else { 0xa9b2be }, 255);
    neo9::color(0xffffff);
    neo9::disc(if boot_on { sx + 35.0 } else { sx + 13.0 }, y + 251.0, 9.0);
    if over(x + 16.0, y + 232.0, MW - 32.0, 38.0) && click { set_boot(!boot_on); boot_on = boots(); }
    heading(x + 24.0, y + 290.0, "広さ");
    neo9::font(15.0, 0);
    neo9::text(x + 24.0, y + 322.0, "画面いっぱいに広げて、一番下に敷く");
    glass(sx, y + 318.0, 48.0, 26.0, 13.0, if wide { BLUE } else { 0xa9b2be }, 255);
    neo9::color(0xffffff);
    neo9::disc(if wide { sx + 35.0 } else { sx + 13.0 }, y + 331.0, 9.0);
    if over(x + 16.0, y + 312.0, MW - 32.0, 38.0) && click { reshape = true; }
    heading(x + 232.0, y + 370.0, "スタートボタン");
    for i in 2 {
        let bx = x + 232.0 + i * 104.0;
        let by = y + 394.0;
        if (i == 1) == kyu { glass(bx - 3.0, by - 3.0, 102.0, 50.0, 9.0, BLUE, 255); glass(bx - 1.0, by - 1.0, 98.0, 46.0, 7.0, 0xffffff, 255); }
        glass(bx, by, 96.0, 44.0, 7.0, 0xe6ebf3, 255);
        draw_mark(bx + 48.0, by + 22.0, i == 1);
        if over(bx, by, 96.0, 44.0) && click { kyu = i == 1; }
    }
    heading(x + 24.0, y + 370.0, "最近使ったもの");
    if menu_button(x + 24.0, y + 396.0, 130.0, "履歴を消す") { recent.resize(0, 0); save_memory(); say("最近使ったものを消しました。アプリとファイルは、そのままです", false); }
}

// ----- スタートボタンのキュー -----

// 竜の子のキュー。覚えておかないので、デスクトップを開くと、いつも「9」から始まる
var kyu = false;
var pic_kyu: i32 = 0;
var cry: f32[>..] = [];              // 「キュー」の波形。初めて鳴くときに作る
var cry_end = 0.0;

// neo9 のページのキュー (kyu.js) と同じ声。「k」の息と、上がって少し下がる高さ
fn make_cry(rate: f64) {
    let two_pi = 6.283185307;
    var seed = 9;
    var x1 = 0.0;                    // 息: 雑音を 2600 Hz のあたりだけ通す
    var x2 = 0.0;
    var y1 = 0.0;
    var y2 = 0.0;
    var breath = 0.0;
    var hz = 560.0;
    var turn = 0.0;                  // 声の波の、何周目か
    for i in (rate * 0.64) as! i64 {
        let t = i / rate;
        var v = 0.0;
        if t < 0.03 {
            seed = (seed * 1103515245 + 12345) % 2147483648;
            let n = (seed as f64) / 1073741824.0 - 1.0;
            let y = 0.10768 * (n - x2) + 1.6636 * y1 - 0.78464 * y2;
            x2 = x1;
            x1 = n;
            y2 = y1;
            y1 = y;
            breath = if t < 0.006 { 0.22 * t / 0.006 } else { breath * 0.99469 };
            v += y * breath;
        }
        let u = t - 0.018;
        if u >= 0.0 && u < 0.62 {
            // 560 → 1180 → 1120 → 900 Hz。数字は、高さの比の対数と、かける秒数
            let bend = if u < 0.13 { 0.7453 / 0.13 } else if u < 0.4 { -0.05219 / 0.27 } else { -0.21869 / 0.22 };
            hz *= 1.0 + bend / rate;
            turn += (hz + 16.0 * u / 0.62 * sin(two_pi * 13.0 * u)) / rate;
            if turn >= 1.0 { turn -= 1.0; }
            let tri = if turn < 0.25 { turn * 4.0 } else if turn < 0.75 { 2.0 - turn * 4.0 } else { turn * 4.0 - 4.0 };
            let loud = if u < 0.03 { u / 0.03 } else if u < 0.42 { 1.0 } else { (0.62 - u) / 0.2 };
            v += loud * (0.26 * tri + 0.07 * sin(two_pi * 2.0 * turn) + 0.025 * sin(two_pi * 3.0 * turn));
        }
        cry.push(min(max(v * 1.4, -1.0), 1.0) as f32);
    }
}

// 鳴いている間に押しても、重ねない。loud は大きさ (1 がふつう)
fn cry_kyu(loud: f64) {
    if neo9::ms() < cry_end { return; }
    let rate = voice_rate();
    if rate == 0 { return; }
    if cry.len == 0 { make_cry(rate); }
    cry_end = neo9::ms() + 660.0;
    if loud == 1.0 { voice(cry[..]); return; }
    var soft_cry: f32[>..] = [];
    for v in cry { soft_cry.push((v * loud) as! f32); }
    voice(soft_cry[..]);
}

// ----- キューの旅 -----

// 壁紙の弧は、手前から奥へ続く丘。KYU のアイコンを押すと、キューが丘を 1 つずつ越えて、小さくなりながら奥へ行く
var trip = false;
var trip_from = 0.0;                 // 押した時刻
var trip_x = 0.0;                    // 押したときの、アイコンのまん中
var trip_y = 0.0;
var trip_said = 0;                   // 何回鳴いたか
var kyu_way: i32[24] = [0; 24];      // 立体のキューを 15 度ずつ回した絵。0 が前、6 が左、12 が後ろ、18 が右
var kyu_egg: i32[16] = [0; 16];      // 卵に入ったキューが、右へ 1 回転する絵
const LEAP = 1.35;                   // アイコンから跳んで、下に着く時刻
const JUMP = 2.35;                   // 転がり終わって、殻から出る時刻
const HILL = 1.2;                    // 丘 1 つにかける秒数
const TOP = JUMP + HILL * 7.0;       // 一番奥の丘の上に着く
const BYE = TOP + 2.3;               // 向こう側へ消える
const TRIP_END = BYE + 1.6;          // アイコンが戻る

// 丘 j (0 が一番奥、6 が一番手前) の、x の所の高さ。make_paper の弧と同じ形
fn hill_y(j: i64, x: f64) -> f64 {
    let big = max(W / 960.0, H / 600.0);
    let a = (x - W + (340.0 - j * 34.0) * big) / ((620.0 - j * 62.0) * big);
    return H + (90.0 - j * 6.0) * big - (440.0 - j * 44.0) * big * sqrt(max(1.0 - a * a, 0.0));
}

// 丘 j を越える所。右へ左へ行き来して、次にどこから顔を出すかを読みにくくする
fn pass_x(j: i64) -> f64 {
    let from_right: f64[7] = [400.0, 170.0, 420.0, 130.0, 340.0, 90.0, 230.0];
    return W - from_right[j] * max(W / 960.0, H / 600.0);
}

fn tall(j: f64) -> f64 { return max(W / 960.0, H / 600.0) * (21.0 + 51.0 * pow(j / 7.0, 1.3)); }

fn soft(u: f64) -> f64 { let c = min(max(u, 0.0), 1.0); return c * c * (3.0 - 2.0 * c); }

// 立体のキューの絵を、1 枚に並べたものから切り分ける
fn cut_kyu() {
    let all = neo9::load(str(HOME, "icons/kyu-3d.webp"));
    for i in 40 {
        let one = neo9::image(128, 128);
        neo9::target(one);
        neo9::clear(-1);
        neo9::draw(all, 0.0 - (i % 8) * 128.0, 0.0 - (i / 8) * 128.0);
        if i < 24 { kyu_way[i] = one; } else { kyu_egg[i - 24] = one; }
    }
    neo9::target(0);
    if all != 0 { drop_image(all); }
}

// 向き (度)。0 が前、90 が左、180 が後ろ、270 が右
fn facing(deg: f64) -> i32 { return kyu_way[((deg + 727.5) / 15.0) as! i64 % 24]; }

// 殻の出入りの、小さなかけら。u は 0 から 1
fn draw_puff(x: f64, y: f64, size: f64, u: f64) {
    if u <= 0.0 || u >= 1.0 { return; }
    neo9::alpha((230.0 * (1.0 - u)) as! i32);
    for i in 9 {
        let a = i * 0.698 + 0.3;
        let r = size * (0.35 + 0.55 * u);
        neo9::color(if i % 3 == 0 { 0xe5b33a } else { 0xfff8e6 });
        neo9::disc(x + cos(a) * r, y + sin(a) * r + size * 0.3 * u * u, size * 0.07 * (1.2 - u));
    }
    neo9::alpha(255);
}

// 足もとの場所で描く。hide の丘より手前には出ない (その丘の壁紙を、上から重ねる)
fn draw_kyu(pic: i32, x: f64, foot: f64, size: f64, angle: f64, hide: i64) {
    neo9::sprite(pic, x, foot - size * 0.44, size * 1.14 / 128.0, angle);
    if hide > 6 { return; }
    let from = (x - size * 0.75) as! i64;
    let low = foot + size * 0.3;
    for i in (size * 1.5) as! i64 + 2 {
        let c = from + i;
        let y = hill_y(hide, c + 0.5) as! i64;
        if y < low && c >= 0 && c < W {
            neo9::clip(c as! i32, y as! i32, 1, (low - y) as! i32 + 1);
            neo9::draw(paper, 0.0, 0.0);
        }
    }
    neo9::clip(0, 0, 0, 0);
}

fn start_trip() {
    if trip { return; }
    trip = true;
    trip_from = neo9::ms();
    trip_said = 0;
}

// n 回目の声。奥へ行くほど小さい
fn far_cry(n: i64, loud: f64) {
    if trip_said >= n { return; }
    trip_said = n;
    cry_kyu(loud);
}

fn draw_trip() {
    if !trip { return; }
    let t = (neo9::ms() - trip_from) / 1000.0;
    if t >= TRIP_END { trip = false; return; }
    far_cry(1, 1.0);
    let land = W - 330.0 * max(W / 960.0, H / 600.0);
    let ground = H - BAR - 8.0;
    if t < JUMP {
        let big = tall(7.0);
        let start_y = trip_y + 30.0;
        let down = land - big * 2.4;                  // 着く所。ここから land まで転がる
        if t < 0.3 { return; }                        // 初めは、アイコンの絵がその場でしゃがむ (draw_home)
        var x = down;
        var y = ground;
        var size = big;
        var turn = 0.0;                               // 何回転したか
        if t < LEAP {
            // 空中で卵に入り、回りながら落ちる
            let u = (t - 0.3) / (LEAP - 0.3);
            x = trip_x + (down - trip_x) * u;
            y = start_y + (ground - start_y) * u * u - 4.0 * u * (1.0 - u) * min(H * 0.2, 170.0);
            size = 60.0 + (big - 60.0) * u;
            turn = 1.25 * u;
        } else {
            // 小さくはねて、転がって止まる
            let u = (t - LEAP) / (JUMP - LEAP);
            x = down + (land - down) * u * (2.0 - u);
            y = ground - max(sin(u * 3.1416 * 2.0), 0.0) * big * 0.35 * (1.0 - u);
            turn = 1.25 + 0.75 * u * (2.0 - u);
        }
        draw_kyu(kyu_egg[(turn * 16.0 + 0.5) as! i64 % 16], x, y, size, 0.0, 7);
        draw_puff(trip_x, trip_y, 60.0, (t - 0.3) / 0.4);
        return;
    }
    draw_puff(land, ground - tall(7.0) * 0.45, tall(7.0), (t - JUMP) / 0.5);
    if t < TOP {
        let k = min(((t - JUMP) / HILL) as! i64, 6);
        let j = 6 - k;                                // 今いる丘
        let u = (t - JUMP) / HILL - k;
        let to = pass_x(j);
        // 前の丘のかげにいた所から
        let x0 = if j == 6 { land } else { pass_x(j + 1) + (to - pass_x(j + 1)) * 0.3 };
        if u < 0.78 || j == 0 {
            // 丘をのぼる。小さく跳ねながら
            let v = min(u / 0.78, 1.0);
            let size = tall(j + 1.0 - v);
            let x = x0 + (to - x0) * v;
            let y0 = if j == 6 { ground } else { hill_y(j + 1, x0) + size * 1.25 };
            let y = y0 + (hill_y(j, to) + size * 0.06 - y0) * soft(v * 1.05);
            let hop = abs(sin(v * 3.1416 * 3.0));
            // 行く先のほうを少し向いて歩く。初めの丘では、殻から出て右を向いた所から
            let way = (if to > x0 { 218.0 } else { 142.0 }) + sin(v * 3.1416 * 3.0) * 14.0;
            let from = if j == 6 { 285.0 } else { way };
            draw_kyu(facing(from + (way - from) * soft(v * 3.0)), x, y - hop * size * 0.2, size, sin(v * 3.1416 * 3.0) * 5.0, j + 1);
        } else {
            // 越えて、丘の向こうへ下りる。横へは、見えないところで動く
            let v = (u - 0.78) / 0.22;
            let size = tall(j);
            let next = pass_x(j - 1);
            draw_kyu(facing(180.0), to + (next - to) * 0.3 * v, hill_y(j, to) + size * (0.06 + 1.25 * v * v) - size * 0.35 * v * (1.0 - v) * 4.0 * (1.0 - v), size, 0.0, j);
        }
        if t > JUMP + HILL * 3.1 { far_cry(2, 0.45); }
        if t > JUMP + HILL * 5.1 { far_cry(3, 0.22); }
        return;
    }
    let x = pass_x(0);
    let size = tall(0.0);
    let edge = hill_y(0, x);
    if t < BYE {
        // 一番奥で振り向いて鳴き、また向こうを向いて跳ぶ
        let u = t - TOP;
        if u > 0.6 { far_cry(4, 0.12); }
        if u < 1.7 {
            let way = 142.0 - 142.0 * soft(u / 0.5) + 180.0 * soft((u - 1.3) / 0.4);
            let hop = if u > 0.5 && u < 1.3 { abs(sin((u - 0.5) * 7.854)) } else { 0.0 };
            draw_kyu(facing(way), x, edge + size * 0.06 - hop * size * 0.25, size, 0.0, 1);
        } else {
            let v = (u - 1.7) / 0.6;
            draw_kyu(facing(180.0), x, edge + size * (0.06 + 1.5 * v * v) - size * 2.4 * v * (1.0 - v), size, 0.0, 0);
        }
        return;
    }
    // 消えた所で、星が 1 つ光る
    let u = (t - BYE) / 0.9;
    if u < 1.0 {
        let r = 11.0 * sin(u * 3.1416) * max(W / 960.0, H / 600.0);
        let y = edge - 14.0;
        neo9::color(0xfff3b0);
        neo9::alpha(240);
        neo9::poly([x, y - r, x + r * 0.2, y - r * 0.2, x + r, y, x + r * 0.2, y + r * 0.2, x, y + r, x - r * 0.2, y + r * 0.2, x - r, y, x - r * 0.2, y - r * 0.2]);
        neo9::alpha(255);
    }
}

// アイコンの絵。いつもの平らなキュー。旅の間は空けておき、終わりにぽんと戻る
fn draw_home(x: f64, y: f64, pic: i32) {
    trip_x = x;
    trip_y = y;
    if !trip { neo9::sprite(pic, x, y, 1.0, 0.0); return; }
    let gone = (neo9::ms() - trip_from) / 1000.0;
    if gone < 0.3 { neo9::sprite(pic, x, y + sin(gone / 0.3 * 3.1416) * 6.0, 1.0, 0.0); return; }
    let left = TRIP_END - (neo9::ms() - trip_from) / 1000.0;
    if left < 0.5 {
        let u = 1.0 - max(left, 0.0) / 0.5;
        neo9::sprite(pic, x, y, max(u * (1.0 + 0.9 * (1.0 - u)), 0.05), 0.0);
    }
}

// ----- 版 -----

var newer: u8[>..] = [];             // いま動いているものと違う版が入っていれば、その番号

// 開いたまま入れ直すと、メモリーに残った前の版が動き続ける。入っている版と比べて、違えば知らせる
fn installed_version() -> u8[>..] {
    var all: u8[>..] = [];
    if !read_file(str(HOME, "neo9.json"), all) { return str(""); }
    let key = "\"version\"";
    var i = 0;
    while i + key.len < all.len && all[i..i + key.len] != key { i += 1; }
    i += key.len;
    while i < all.len && all[i] != '"' { i += 1; }
    let a = i + 1;
    var b = a;
    while b < all.len && all[b] != '"' { b += 1; }
    if b >= all.len { return str(""); }
    return str(all[a..b]);
}

fn check_version() {
    if update == FETCHING { return; }
    let v = installed_version();
    if v.len == 0 || v[..] == VERSION { newer.resize(0, 0); return; }
    if newer[..] == v[..] { return; }
    newer.resize(0, 0);
    newer.append(v[..]);
    say(str("デスクトップ ", newer[..], " が入っています。いま動いているのは ", VERSION, " です。開いているデスクトップを全部閉じてから、もう一度 desk & と打ってください"), true);
}

// 画面いっぱいのときは窓の題が見えないので、壁紙の右下に出す
fn draw_version() {
    if !wide && newer.len == 0 { return; }
    let s: u8[>..] = if newer.len > 0 { str("neo9 デスクトップ ", VERSION, " (", newer[..], " が入っています。閉じて開き直してください)") } else { str("neo9 デスクトップ ", VERSION) };
    neo9::font(13.0, 0);
    let w = neo9::textw(s[..]);
    glass(W - 32.0 - w, H - BAR - 34.0, w + 20.0, 24.0, 6.0, 0xffffff, 190);
    neo9::color(INK);
    neo9::text(W - 22.0 - w, H - BAR - 29.0, s[..]);
}

// ----- アップデート -----
// GitHub にある版は、pkg install に答えずに読む (答えがなければ、pkg は版を出すだけで何も変えない)

const SOURCE = "suzumrnob/neo9-desk";
const FOUND = "/h0/TMP/desk.new";    // pkg の出した文字
const AGAIN = "/h0/TMP/desk.again";  // アップデートで開き直すときの印。このときは autostart を動かさない
const IDLE = 0;
const CHECKING = 1;
const FETCHING = 2;
var update = IDLE;
var update_at = 0.0;                 // 始めた時刻
var offer: u8[>..] = [];             // GitHub にある、新しい版
var asking = false;                  // 「アップデートしますか?」を出している
var failed = false;

fn ask_github() {
    if update != IDLE || running("pkg") != 0 { return; }
    if start(str("pkg install ", SOURCE, " </nil >", FOUND, " >>/h0/TMP/desk.err")[..]) < 0 { return; }
    update = CHECKING;
    update_at = neo9::ms();
}

// 1.10 は 1.9 より新しい
fn is_newer(a: const u8[:], b: const u8[:]) -> bool {
    var i = 0;
    var j = 0;
    while i < a.len || j < b.len {
        var x = 0;
        var y = 0;
        while i < a.len && a[i] != '.' { if a[i] >= '0' && a[i] <= '9' { x = x * 10 + (a[i] - '0'); } i += 1; }
        while j < b.len && b[j] != '.' { if b[j] >= '0' && b[j] <= '9' { y = y * 10 + (b[j] - '0'); } j += 1; }
        if x != y { return x > y; }
        i += 1;
        j += 1;
    }
    return false;
}

fn begin_update() {
    if working { say("TERM で動いている命令が終わってから、もう一度押してください", true); return; }
    if running("pkg") != 0 { say("ほかの pkg が動いています。終わってから、もう一度押してください", true); return; }
    if start(str("pkg install -y ", SOURCE, " </nil >", FOUND, " >>/h0/TMP/desk.err")[..]) < 0 { say("アップデートを始められません。ほかのアプリを閉じてから、もう一度押してください", true); return; }
    update = FETCHING;
    update_at = neo9::ms();
    failed = false;
}

// pkg が終わったかを見て、次へ進む
fn update_work() {
    if update == IDLE || neo9::ms() < update_at + 1500.0 || running("pkg") != 0 { return; }
    let was = update;
    update = IDLE;
    if was == CHECKING {
        // つながらないときなどは、何も出さずに次の機会を待つ
        var all: u8[>..] = [];
        if !read_file(FOUND, all) { return; }
        each_split(all[..], '\n') {
            if starts_with(it, "desk ") {
                var e = 5;
                while e < it.len && it[e] != ' ' { e += 1; }
                if is_newer(it[5..e], VERSION) { offer.resize(0, 0); offer.append(it[5..e]); asking = true; failed = false; }
            }
        };
        return;
    }
    if installed_version()[..] != offer[..] { failed = true; return; }
    asking = false;
    check_version();
    if how_many("desk") > 1 { return; }      // ほかにも開いていると、前の版がメモリーに残る。閉じ方は check_version が知らせる
    save_memory();
    let _ = write_file(AGAIN, "1");
    if start("(sleep 1; desk)") < 0 { return; }
    neo9::close();
    exit(0);
}

const AW = 420.0;
const AH = 176.0;

fn draw_ask() {
    let x = (W - AW) / 2.0;
    let y = (H - BAR - AH) / 2.0;
    glass(x + 2.0, y + 5.0, AW, AH, 10.0, 0x000000, 50);
    glass(x, y, AW, AH, 10.0, 0xfbfbfd, 252);
    neo9::font(17.0, 1);
    neo9::color(INK);
    let busy = update == FETCHING;
    let title: u8[>..] = if busy { str("デスクトップ ", offer[..], " にしています…") } else if failed { str("アップデートが途中で止まりました") } else { str("デスクトップの新しい版 ", offer[..], " が出ています") };
    neo9::text(x + 24.0, y + 22.0, title[..]);
    neo9::font(15.0, 0);
    let ask: u8[>..] = if busy { str("終わると、デスクトップを自動で開き直します。") } else if failed { str("網につながっているかを確かめて、もう一度試してください。") } else { str("アップデートしますか? (今は ", VERSION, ")") };
    neo9::text(x + 24.0, y + 56.0, ask[..]);
    neo9::font(13.0, 0);
    neo9::color(GREY);
    neo9::text(x + 24.0, y + 86.0, if failed { "それまで、このデスクトップは閉じないでください。" } else { "ほかのアプリの窓、壁紙、履歴は、そのまま残ります。" });
    if busy { return; }
    if menu_button(x + AW - 244.0, y + AH - 50.0, 104.0, if failed { "もう一度" } else { "はい" }) { begin_update(); }
    if menu_button(x + AW - 128.0, y + AH - 50.0, 104.0, "あとで") { asking = false; }
}

// ----- アイコンと下の帯 -----

fn draw_icons() {
    let rows = max(((H - BAR - 14.0) / 104.0) as! i64, 1);
    var n = 0;
    var want = -1;
    for i in apps.len {
        if apps[i].show {
            let x = 10.0 + (n / rows) * 100.0;
            let y = 14.0 + (n % rows) * 104.0;
            n += 1;
            if over(x, y, 96.0, 100.0) {
                if !trip || apps[i].exec != "@kyu" { glass(x, y, 96.0, 100.0, 6.0, 0xffffff, 90); }
                if click { want = i; }
            }
            if apps[i].exec == "@kyu" { draw_home(x + 48.0, y + 38.0, apps[i].big); }
            else { neo9::draw(apps[i].big, x + 16.0, y + 6.0); }
            neo9::font(14.0, 1);
            neo9::color(if paper_kind == 3 { 0xf2f5fb } else { 0x17324f });
            label(x + 3.0, y + 76.0, 90.0, apps[i].name);
        }
    }
    if want >= 0 { launch_or_show(want); }
}

fn two(n: i32) -> u8[>..] { return str(if n < 10 { "0" } else { "" }, n); }

// autostart は設定のファイルなので、下の帯には並べない
fn on_bar(i: i64) -> bool { return apps[i].show && apps[i].exec != "@autostart" && apps[i].exec != "@kyu"; }

// スタートボタンの絵。まん中の場所で決める
fn draw_mark(x: f64, y: f64, dragon: bool) {
    if dragon && pic_kyu > 0 { neo9::draw(pic_kyu, x - 18.0, y - 18.0); return; }
    glass(x - 13.0, y - 13.0, 26.0, 26.0, 7.0, BLUE, 255);
    neo9::font(19.0, 1);
    neo9::color(0xffffff);
    neo9::text(x - neo9::textw("9") / 2.0, y - 10.0, "9");
}

// ----- 開いたときの「9」 -----

// 左の外から落ちて、下の帯の上を転がり、検索枠に当たって止まる。止まるまでは絵だけで、押しても動かない
var rolling = true;
var roll_from = 0.0;                 // 転がり始めた時刻
var pic_nine: i32 = 0;               // 回すので、2 倍の大きさで描いておく
const ROLL_FALL = 0.75;              // 落ちるまでの秒数
const ROLL_HIT = 4.4;                // 検索枠に当たる
const ROLL_END = 5.0;                // 止まる

fn make_nine() {
    pic_nine = neo9::image(60, 60);
    neo9::target(pic_nine);
    neo9::clear(-1);
    glass(4.0, 4.0, 52.0, 52.0, 14.0, BLUE, 255);
    neo9::font(38.0, 1);
    neo9::color(0xffffff);
    neo9::text(30.0 - neo9::textw("9") / 2.0, 10.0, "9");
    neo9::target(0);
}

// home はスタートボタンのまん中
fn draw_roll(home: f64) {
    if roll_from == 0.0 { roll_from = neo9::ms(); }
    let t = (neo9::ms() - roll_from) / 1000.0;
    if t >= ROLL_END { rolling = false; return; }
    let floor = H - BAR + 37.0;
    let hit = home + 8.6;            // 検索枠の左の端に、右の角が触れる所
    var cx = home;
    if t < ROLL_HIT {
        let u = t / ROLL_HIT;
        cx = -20.0 + (hit + 20.0) * u * (1.55 - 0.55 * u);
    } else {
        let u = (t - ROLL_HIT) / (ROLL_END - ROLL_HIT);
        cx = home + 8.6 * (1.0 - u) * (1.0 - u);
    }
    // 転がった長さの分だけ回す。止まる所で、ちょうどまっすぐになる
    let turn = (cx - home) / 14.64;
    // 角の丸い四角なので、傾くと中心が少し上がる
    let rise = 7.0 + 6.0 * (abs(sin(turn)) + abs(cos(turn)));
    // 落ちて、2 回小さくはねる
    let drop = H * 0.55 - BAR;
    var up = 0.0;
    if t < ROLL_FALL { let f = t / ROLL_FALL; up = drop * (1.0 - f * f); }
    else if t < ROLL_FALL + 0.5 { let f = (t - ROLL_FALL) / 0.5; up = drop * 0.44 * f * (1.0 - f); }
    else if t < ROLL_FALL + 0.75 { let f = (t - ROLL_FALL - 0.5) / 0.25; up = drop * 0.11 * f * (1.0 - f); }
    neo9::sprite(pic_nine, cx, floor - rise - up, 0.5, turn * 57.29578);
}

fn draw_bar() {
    let y = H - BAR;
    neo9::color(0xeef4fb);
    neo9::alpha(232);
    neo9::bar(0.0, y, W, BAR);
    neo9::alpha(255);
    neo9::color(0xc9d6e6);
    neo9::bar(0.0, y, W, 1.0);
    var count = 0;
    for i in apps.len { if on_bar(i) { count += 1; } }
    var x = (W - 252.0 - count * 46.0) / 2.0;
    // スタート
    let home = x + 22.0;
    let ready = !rolling;            // 転がっている間は、まだボタンではない
    if ready && (over(x, y, 44.0, BAR) || starting) { glass(x + 1.0, y + 4.0, 42.0, 40.0, 5.0, 0xffffff, 200); }
    if ready { draw_mark(home, y + 24.0, kyu); }
    if ready && over(x, y, 44.0, BAR) && click && kyu { cry_kyu(1.0); }
    if ready && over(x, y, 44.0, BAR) && click { if starting { starting = false; } else { open_start(); } }
    x += 46.0;
    // 検索枠
    let hot = over(x, y + 7.0, 196.0, 34.0);
    glass(x, y + 7.0, 196.0, 34.0, 17.0, 0xb9c9dc, 255);
    glass(x + 1.0, y + 8.0, 194.0, 32.0, 16.0, if searching || hot { 0xffffff } else { 0xf7fafd }, 255);
    neo9::color(if searching { BLUE } else { GREY });
    neo9::pen(1.8);
    neo9::circle(x + 19.0, y + 22.5, 5.5);
    neo9::line(x + 23.0, y + 26.5, x + 27.5, y + 31.0);
    neo9::font(15.0, 0);
    if searching {
        neo9::color(INK);
        var from = 0;
        while from < query.len && neo9::textw(query[from..]) > 144.0 { from += 1; while from < query.len && query[from] >= 128 && query[from] < 192 { from += 1; } }
        neo9::text(x + 36.0, y + 16.0, query[from..]);
        if (neo9::ms() as! i64 / 500) % 2 == 0 { neo9::color(BLUE); neo9::bar(x + 37.0 + neo9::textw(query[from..]), y + 15.0, 1.6, 18.0); }
    } else { neo9::text(x + 36.0, y + 16.0, "検索"); }
    if hot && click { starting = false; if searching { searching = false; } else { open_search(); } }
    x += 206.0;
    var want = -1;
    for i in apps.len {
        if on_bar(i) {
            if over(x, y, 44.0, BAR) {
                glass(x + 1.0, y + 4.0, 42.0, 40.0, 5.0, 0xffffff, 200);
                if click { want = i; }
            }
            draw_small(i, x + 22.0, y + 23.0, 0.88);
            if apps[i].busy { neo9::color(BLUE); neo9::round(x + 14.0, y + 41.0, 16.0, 3.0, 1.5); }
            x += 46.0;
        }
    }
    if want >= 0 { searching = false; starting = false; launch(want, ""); }
    let days = ["日", "月", "火", "水", "木", "金", "土"];
    neo9::font(14.0, 0);
    neo9::color(INK);
    let t = str(two(now(3)), ":", two(now(4)));
    let d = str(now(0), "月", now(1), "日 (", days[now(2)], ")");
    neo9::text(W - 16.0 - neo9::textw(t[..]), y + 6.0, t[..]);
    neo9::text(W - 16.0 - neo9::textw(d[..]), y + 25.0, d[..]);
    if rolling { draw_roll(home); if !rolling { draw_mark(home, y + 24.0, kyu); } }
}

// ----- 全体 -----

// 動いているアプリの印を、1 秒に 2 回ほど直す
fn check_running() {
    for i in apps.len {
        apps[i].busy = if apps[i].exec == "@files" { pan_open[FOLDER] } else if apps[i].exec == "@term" { pan_open[TERM] } else { running(command(apps[i].exec)) != 0 };
    }
    if watching >= 0 {
        if apps[watching].busy { watching = -1; }
        else if neo9::ms() > give_up {
            say(str(apps[watching].name, " が開きません。neo9 の端末に出ている知らせを見てください"), true);
            watching = -1;
        }
    }
}

// マウスの下で、一番手前にある層
fn find_aim() -> i64 {
    if asking && inside((W - AW) / 2.0, (H - BAR - AH) / 2.0, AW, AH) { return ASK; }
    if saying.len > 0 { let h = message_height(); if inside(W - 414.0, message_top(h), 400.0, h) { return MESSAGE; } }
    if searching { let h = search_height(); if inside((W - SW) / 2.0, H - BAR - h - 10.0, SW, h) { return SEARCH; } }
    if starting && inside((W - MW) / 2.0, H - BAR - MH - 10.0, MW, MH) { return START; }
    if my >= H - BAR { return TASKBAR; }
    if pan_open[front] && inside(pan_x[front], pan_y[front], PW, PH) { return PANEL + front; }
    let other = 1 - front;
    if pan_open[other] && inside(pan_x[other], pan_y[other], PW, PH) { return PANEL + other; }
    return ICONS;
}

fn draw_panel(p: i64) {
    if !pan_open[p] { return; }
    layer = PANEL + p;
    if p == FOLDER { draw_folder(); } else { draw_term(); }
}

fn main() {
    load_memory();
    guard open_window() else { print("窓を開けません。もう一度 desk と打ってください"); exit(1); }
    guard_keys();
    neo9::fps(30.0);
    make_paper();
    pic_folder = picture("folder", 64);
    pic_folder_small = picture("folder", 32);
    pic_term_small = picture("term", 32);
    pic_file = picture("file", 64);
    pic_sound = picture("audio-midi", 64);
    pic_text = picture("text", 64);
    pic_image = picture("image", 64);
    pic_kyu = picture("kyu", 36);
    cut_kyu();
    make_nine();
    let _ = read_file(str(HOME, "globs"), globs);
    load_apps();
    add_inside("ファイル", "@files", "folder", "files;folder;フォルダー;");
    add_inside("TERM", "@term", "term", "term;terminal;shell;neo9;端末;命令;ターミナル;");
    add_inside("autostart", "@autostart", "rocket", "autostart;startup;atdate;every;自動;起動;じどう;");
    add_inside("KYU", "@kyu", "kyu", "kyu;キュー;きゅー;竜;りゅう;");
    let _ = chdir_to("/h0/USER");
    where_am_i();
    put("neo9 の命令を打てます。一覧は help、終わるときは exit\n");
    go("/h0/USER");
    var tick = 0;
    loop {
        poll();
        term_work();
        if tick % 15 == 0 { check_running(); }
        if tick % 90 == 10 { check_version(); }
        if tick % 15 == 5 { update_work(); }
        if tick % 648000 == 150 && !asking { ask_github(); }      // 開いて 5 秒後と、そのあと 6 時間ごと
        tick += 1;
        if saying.len > 0 && neo9::ms() > until { saying.resize(0, 0); }

        // 打ったものは、検索、TERM の順に受ける。どちらもなければ検索を始める
        if searching { search_keys(); }
        else if pan_open[TERM] && front == TERM && !starting { term_keys(); }
        else {
            var letters = false;
            for k in typed { if k >= 32 { letters = true; } }
            if starting && !letters { start_keys(); }
            if letters { starting = false; open_search(); search_keys(); }
        }

        if dragging >= 0 {
            if (neo9::mouseb() & 1) == 0 { dragging = -1; }
            else {
                pan_x[dragging] = min(max(mx - grab_x, 60.0 - PW), W - 60.0);
                pan_y[dragging] = min(max(my - grab_y, 0.0), H - BAR - 38.0);
            }
        }
        aim = find_aim();
        let close_search = searching && click && aim != SEARCH && aim != TASKBAR;
        if starting && click && aim != START && aim != TASKBAR && aim != MESSAGE { starting = false; }

        neo9::draw(paper, 0.0, 0.0);
        draw_trip();
        if tick % 8 == 0 && fly_look() < 0 { say("desktopfly の絵を読めません。PNG、JPEG、GIF、WebP が使えます", true); }
        fly_frame(W, H - BAR);
        draw_version();
        layer = ICONS;
        draw_icons();
        let top = front;             // 描いている間に入れかわっても、このコマの順は変えない
        draw_panel(1 - top);
        draw_panel(top);
        if searching { layer = SEARCH; draw_search(); }
        if starting { layer = START; draw_start(); }
        layer = TASKBAR;
        draw_bar();
        if asking { layer = ASK; draw_ask(); }
        layer = MESSAGE;
        draw_message();
        if close_search { searching = false; }
        neo9::show();
        if reshape { change_shape(); }
        if tick == 2 { run_autostart(); }      // 初めの画面を出してから。始まったアプリは、デスクトップの手前に出る
    }
}
