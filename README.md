# neo9 のデスクトップ (desk)

![アクセス数 (今日 / 累計)](https://hits.sh/github.com/suzumrnob/neo9-desk.svg?view=today-total&label=%E3%82%A2%E3%82%AF%E3%82%BB%E3%82%B9&color=0067c0)

ブラウザーで動く [neo9](https://github.com/suzumrnob/neo9) に、デスクトップを足すパッケージです。neo9 の本体は変えません。

## 入れる

neo9 の端末で、次のように打ちます。

    pkg install suzumrnob/neo9-desk
    desk &

「入れますか? (y/n)」に `y` と答えます。PIANO (約 19 MB) と Qt (約 23 MB) が入っていなければ、一緒に入ります。やめるときは `pkg remove desk` です。

## 付いているもの

スタート、検索、最近使ったもの、ファイル、TERM、メモ帳、お絵かき。PIANO はアイコンから開きます。

- **autostart**: ロケットのアイコンを押すと、メモ帳で開きます。書いた命令が、デスクトップを開くたびに動きます。書き方は neo9 の `startup` と同じで、`atdate` と `every` も使えます。
- **desktopfly**: 壁紙の上に、数秒だけ絵を流します。例: `desktopfly santa`
- **画面いっぱい**: スタートの「設定」で入れます。デスクトップがいつも一番下になり、アプリは手前に出ます。新しい neo9 が要ります。

## 新しくする

0.7 からは、デスクトップを開くと、GitHub に新しい版があるかを見に行きます。あれば「アップデートしますか?」と尋ね、「はい」で新しくして、開き直します。壁紙と履歴は残ります。

0.6 までのものは、開いているデスクトップを全部閉じてから、入れるときと同じ `pkg install suzumrnob/neo9-desk` を打ちます。

今の版は、窓の題と、スタートの「設定」に出ます。画面いっぱいのときは、右下に出ます。

## 利用条件

このパッケージのコードは [MIT License](LICENSE) です。中で使っている部品 (Qt は LGPL-3.0 など) と条件の文書は、[LICENSES](LICENSES/README.md) にまとめてあります。
