# 使っている部品と、その条件

文書の場所は、パッケージの一番上から見たものです。

| もの | もとの場所 | 条件 | 文書 |
|---|---|---|---|
| デスクトップ、メモ帳、起動の部品 | このパッケージ | MIT | `LICENSE` |
| お絵かき (`oekaki`)、メモ帳のもと | neo9 の見本 `paint.c` と `memo.cpp` https://github.com/suzumrnob/neo9 | MIT | `LICENSE` |
| アイコン (TERM のほか。大きさを変えた) | https://github.com/microsoft/fluentui-emoji | MIT | `icons/LICENSE-fluentui-emoji.txt` |
| Qt 6.8.3 (`memocho` の中) | https://github.com/qt/qtbase のタグ v6.8.3。neo9 用の変更は neo9 の `qt/` | LGPL-3.0 | `LICENSES/Qt-LGPL-3.0.txt` `LICENSES/Qt-GPL-3.0.txt` `LICENSES/Qt-BSD-3-Clause.txt` |
| Qt の中の小さな部品 | 文書の中に書いてあります | いろいろ | `LICENSES/Qt-THIRD-PARTY.txt` |
| Goose (`desk` の中) | https://github.com/aardappel/goose | Apache-2.0 | `LICENSES/Goose-Apache-2.0.txt` |
| C と C++ の基本の部品 | wasi-libc、LLVM | MIT、Apache-2.0 (LLVM の例外つき) | `LICENSES/wasi-libc-*.txt` `LICENSES/llvm-LICENSE.txt` |

`memocho` は Qt を使っています。ソースは `memocho.cpp` です。変えた Qt と組み合わせ直すときは、その Qt で作った `pkg qt` を入れ、`qt memocho.cpp` と打ちます。

Qt、Windows、OS-9 などの名前は、それぞれの持ち主の商標や製品名です。このパッケージは、これらの会社や団体とは関係がありません。
