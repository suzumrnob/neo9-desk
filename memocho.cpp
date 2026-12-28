// メモ帳。neo9 の Qt の見本 memo.cpp をもとに、文字だけを扱うようにしたもの。
//   qt memocho.cpp; memocho [ファイル]
#include <QtWidgets>

class Memo : public QMainWindow
{
    Q_OBJECT
public:
    Memo()
    {
        setCentralWidget(edit = new QPlainTextEdit);
        edit->setTabStopDistance(edit->fontMetrics().horizontalAdvance(' ') * 8);
        QMenu *file = menuBar()->addMenu("ファイル(&F)");
        QAction *fresh = file->addAction("新しく作る", this, [this] { if (keep()) { edit->clear(); crlf = bom = false; setName({}); } });
        QAction *open = file->addAction("開く...", QKeySequence::Open, this, [this] {
            if (!keep()) return;
            QString n = QFileDialog::getOpenFileName(this, "開く", folder(), "文字のファイル (*.txt *.md *.csv *.c *.h *.cpp *.goose *.rb *.b09 *.pas *.html *.json);;すべて (*)");
            if (!n.isEmpty()) load(n);
        });
        QAction *keepit = file->addAction("保存", QKeySequence::Save, this, [this] { save(name); });
        file->addAction("名前を付けて保存...", QKeySequence("Ctrl+Shift+S"), this, [this] { save({}); });
        file->addSeparator();
        file->addAction("終わる", QKeySequence("Ctrl+Q"), this, &QWidget::close);

        QMenu *e = menuBar()->addMenu("編集(&E)");
        QAction *undo = e->addAction("元に戻す", QKeySequence::Undo, edit, &QPlainTextEdit::undo);
        QAction *redo = e->addAction("やり直す", QKeySequence::Redo, edit, &QPlainTextEdit::redo);
        e->addSeparator();
        e->addAction("切り取り", QKeySequence::Cut, edit, &QPlainTextEdit::cut);
        e->addAction("コピー", QKeySequence::Copy, edit, &QPlainTextEdit::copy);
        e->addAction("貼り付け", QKeySequence::Paste, edit, &QPlainTextEdit::paste);
        e->addAction("すべて選ぶ", QKeySequence::SelectAll, edit, &QPlainTextEdit::selectAll);
        e->addSeparator();
        QAction *look = e->addAction("さがす...", QKeySequence("Ctrl+F"), this, [this] {
            bool ok;
            QString w = QInputDialog::getText(this, "さがす", "言葉:", QLineEdit::Normal, word, &ok);
            if (ok && !w.isEmpty()) { word = w; next(); }
        });
        e->addAction("次をさがす", QKeySequence("Ctrl+G"), this, [this] { if (!word.isEmpty()) next(); });

        QToolBar *t = addToolBar("道具");
        t->setMovable(false);
        t->addActions({fresh, open, keepit});
        t->addSeparator();
        t->addActions({undo, redo, look});
        t->addSeparator();
        auto *size = new QSpinBox;
        size->setRange(8, 48);
        size->setSuffix(" pt");
        size->setToolTip("文字の大きさ");
        t->addWidget(size);
        connect(size, &QSpinBox::valueChanged, this, [this](int n) { QFont f = edit->font(); f.setPointSize(n); edit->setFont(f); });
        size->setValue(13);

        statusBar()->addPermanentWidget(where = new QLabel);
        connect(edit, &QPlainTextEdit::cursorPositionChanged, this, &Memo::tell);
        connect(edit, &QPlainTextEdit::textChanged, this, &Memo::tell);
        connect(edit->document(), &QTextDocument::modificationChanged, this, &QWidget::setWindowModified);
        setName({});
        tell();
        resize(680, 480);
        edit->setFocus();
    }
    void load(const QString &n)
    {
        QFile f(n);
        if (!f.exists()) { setName(n); statusBar()->showMessage("新しいファイルです。保存すると作られます", 5000); return; }
        if (!f.open(QFile::ReadOnly)) { bad(n + " を開けません。\nフォルダーではないか、名前が合っているかを確かめてください。"); return; }
        QByteArray b = f.readAll();
        if (f.error() != QFile::NoError) { bad(n + " を終わりまで読めませんでした。\nもう一度開いてください。"); return; }
        QStringDecoder d(QStringDecoder::Utf8, QStringDecoder::Flag::ConvertInitialBom);
        QString s = d(b);
        if (d.hasError() || b.contains('\0')) {
            bad(n + " は、このメモ帳では開けません。\n文字のファイルではないか、文字の種類が UTF-8 ではありません (古い Windows の Shift_JIS など)。\nそのまま保存すると中身が壊れるので、開かずにおきました。UTF-8 で保存し直したものを使ってください。");
            return;
        }
        bom = s.startsWith(QChar(0xfeff));
        if (bom) s.remove(0, 1);
        crlf = s.contains("\r\n");
        edit->setPlainText(s);
        setName(n);
    }
protected:
    void closeEvent(QCloseEvent *e) override { if (keep()) e->accept(); else e->ignore(); }
private:
    void bad(const QString &s) { QMessageBox::warning(this, "メモ帳", s); }
    QString folder() const { return name.isEmpty() ? QString("/h0/USER") : QFileInfo(name).absolutePath(); }
    void tell()
    {
        QTextCursor c = edit->textCursor();
        where->setText(QString("%1 行 %2 桁   %3 文字 ").arg(c.blockNumber() + 1).arg(c.positionInBlock() + 1).arg(edit->document()->characterCount() - 1));
    }
    void next()
    {
        if (edit->find(word)) return;
        QTextCursor at = edit->textCursor();
        edit->moveCursor(QTextCursor::Start);
        if (edit->find(word)) { statusBar()->showMessage("終わりまで来たので、初めからさがしました", 3000); return; }
        edit->setTextCursor(at);
        statusBar()->showMessage("「" + word + "」は見つかりません", 4000);
    }
    bool save(QString n)
    {
        if (n.isEmpty()) n = QFileDialog::getSaveFileName(this, "保存", name.isEmpty() ? QString("/h0/USER/memo.txt") : name);
        if (n.isEmpty()) return false;
        QString s = edit->toPlainText();
        if (crlf) s.replace("\n", "\r\n");
        if (bom) s.prepend(QChar(0xfeff));
        QByteArray b = s.toUtf8();
        QFile f(n);
        bool ok = f.open(QFile::WriteOnly) && f.write(b) == b.size() && f.flush();
        f.close();
        if (ok) { QFile r(n); ok = r.open(QFile::ReadOnly) && r.readAll() == b; }
        if (!ok) { bad(n + " に保存できませんでした。\nディスクの空きを確かめるか、別の名前で保存してください。書いた文字は、この窓に残っています。"); return false; }
        setName(n);
        statusBar()->showMessage("保存しました", 3000);
        return true;
    }
    bool keep()
    {
        if (!edit->document()->isModified()) return true;
        QMessageBox m(QMessageBox::Question, "メモ帳", "変えたところを保存しますか？", QMessageBox::NoButton, this);
        auto *yes = m.addButton("保存する", QMessageBox::AcceptRole), *no = m.addButton("保存しない", QMessageBox::DestructiveRole);
        m.setEscapeButton(m.addButton("やめる", QMessageBox::RejectRole));
        m.setDefaultButton(yes);
        m.exec();
        return m.clickedButton() == yes ? save(name) : m.clickedButton() == no;
    }
    void setName(const QString &n) { name = n; edit->document()->setModified(false); setWindowTitle((n.isEmpty() ? "名前なし" : QFileInfo(n).fileName()) + "[*] - メモ帳"); }
    QPlainTextEdit *edit;
    QLabel *where;
    QString name, word;
    bool crlf = false, bom = false;     // 開いたときの改行と印を、保存でも変えない
};

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    Memo m;
    m.show();
    if (argc > 1) m.load(QFileInfo(QString::fromUtf8(argv[1])).absoluteFilePath());
    return app.exec();
}
#include "memocho.moc"