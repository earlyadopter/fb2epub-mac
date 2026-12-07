#!/usr/bin/env python3
"""Regenerates Tests/Fixtures. All texts are public domain (Pushkin 1829/1836,
Shevchenko 1845, Carroll 1865, John 1:1, Analects, Genesis 1:1)."""
import base64
import pathlib
import struct
import zipfile
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent / "Tests" / "Fixtures"
BROKEN = ROOT / "broken"


def png(width, height, rgb):
    raw = b"".join(b"\x00" + bytes(rgb) * width for _ in range(height))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


COVER = base64.encodebytes(png(60, 90, (120, 30, 40))).decode()
HEADER = ('<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" '
          'xmlns:l="http://www.w3.org/1999/xlink">')

RU_BODY = HEADER + """
<description>
 <title-info>
  <genre>prose_rus_classic</genre>
  <author><first-name>Александр</first-name><middle-name>Сергеевич</middle-name><last-name>Пушкин</last-name></author>
  <book-title>Капитанская дочка (отрывки)</book-title>
  <annotation><p>Отрывки из повести и стихотворение «Зимнее утро». Тестовый файл.</p></annotation>
  <date value="1836-01-01">1836</date>
  <coverpage><image l:href="#cover.png"/></coverpage>
  <lang>ru</lang>
  <sequence name="Тестовая серия" number="1"/>
 </title-info>
 <document-info>
  <author><nickname>fb2epub</nickname></author>
  <date>2026</date>
  <id>6f1c3a52-8d2e-4b7a-9c1f-2a3b4c5d6e7f</id>
  <version>1.0</version>
 </document-info>
</description>
<body>
 <title><p>Александр Пушкин</p><p>Капитанская дочка</p></title>
 <epigraph><p>Береги честь смолоду.</p><text-author>Пословица</text-author></epigraph>
 <section id="part1">
  <title><p>Часть первая</p></title>
  <section id="ch1">
   <title><p>Глава I</p><p>Сержант гвардии</p></title>
   <epigraph>
    <p>— Был бы гвардии он завтра ж капитан.</p>
    <p>— Того не надобно; пусть в армии послужит.</p>
    <p>— Изрядно сказано! пускай его потужит…</p>
    <p>………………………………………</p>
    <p>Да кто его отец?</p>
    <text-author>Княжнин</text-author>
   </epigraph>
   <p>Отец мой Андрей Петрович Гринёв в молодости своей служил при графе Минихе и вышел в отставку премьер-майором в 17.. году.<a l:href="#n1" type="note">[1]</a> С тех пор жил он в своей Симбирской деревне, где и женился на девице Авдотье Васильевне Ю., дочери бедного тамошнего дворянина.</p>
   <p>Нас было девять человек детей. Все мои братья и сёстры умерли во младенчестве.</p>
   <empty-line/>
   <p><emphasis>Матушка</emphasis> была ещё мною брюхата, как уже я был записан в Семёновский полк <strong>сержантом</strong>.<a l:href="#n2" type="note">[2]</a></p>
  </section>
  <section id="ch2">
   <title><p>Глава II</p><p>Вожатый</p></title>
   <image l:href="#cover.png"/>
   <p>Я прибыл в Оренбург… «Ну, брат, — сказал он, — вот и метель!»</p>
   <cite><p>Цитата внутри главы, с ё и ъ: объём, съезд, подъезд.</p><text-author>Неизвестный</text-author></cite>
   <p>Ссылка на <a l:href="#ch1">первую главу</a> и на сноску<a l:href="#n1" type="note">[1]</a>.</p>
  </section>
 </section>
 <section id="winter">
  <title><p>Зимнее утро</p></title>
  <poem>
   <title><p>Зимнее утро</p></title>
   <stanza>
    <v>Мороз и солнце; день чудесный!</v>
    <v>Еще ты дремлешь, друг прелестный —</v>
    <v>Пора, красавица, проснись:</v>
    <v>Открой сомкнуты негой взоры</v>
    <v>Навстречу северной Авроры,</v>
    <v>Звездою севера явись!</v>
   </stanza>
   <stanza>
    <v>Вечор, ты помнишь, вьюга злилась,</v>
    <v>На мутном небе мгла носилась;</v>
    <v>Луна, как бледное пятно,</v>
    <v>Сквозь тучи мрачные желтела,</v>
    <v>И ты печальная сидела —</v>
    <v>А нынче… погляди в окно:</v>
   </stanza>
   <date>1829</date>
  </poem>
 </section>
</body>
<body name="notes">
 <title><p>Примечания</p></title>
 <section id="n1"><title><p>1</p></title><p>Миних Бурхард Кристоф — генерал-фельдмаршал русской армии.</p></section>
 <section id="n2"><title><p>2</p></title><p>Семёновский полк — один из старейших гвардейских полков.</p></section>
</body>
<binary id="cover.png" content-type="image/png">""" + COVER + """</binary>
</FictionBook>
"""

EN_BODY = HEADER + """
<description>
 <title-info>
  <author><first-name>Lewis</first-name><last-name>Carroll</last-name></author>
  <book-title>Alice (sample)</book-title>
  <lang>en</lang>
 </title-info>
 <publish-info><publisher>Macmillan</publisher><year>1865</year></publish-info>
</description>
<body>
 <section>
  <p>Alice was beginning to get very tired of sitting by her sister on the bank, and of having nothing to do: once or twice she had peeped into the book her sister was reading, but it had no pictures or conversations in it, ‘and what is the use of a book,’ thought Alice ‘without pictures or conversations?’</p>
  <section><p>An untitled nested section.</p></section>
 </section>
 <section>
  <title><p>Formatting</p></title>
  <subtitle>A subtitle</subtitle>
  <p>H<sub>2</sub>O, E = mc<sup>2</sup>, <strikethrough>struck</strikethrough>, <code>code()</code>, <style name="x">styled</style>, an inline <image l:href="#dot"/> image, and <a l:href="https://www.gutenberg.org/ebooks/11">a link</a>.</p>
  <table>
   <tr><th>Name</th><th>Role</th></tr>
   <tr><td>Alice</td><td>Heroine</td></tr>
   <tr><td colspan="2">The White Rabbit</td></tr>
  </table>
  <p>Ampersand &amp; less-than &lt; greater-than &gt; quotes "double" 'single'.</p>
 </section>
</body>
<binary id="dot" content-type="image/png">""" + base64.encodebytes(png(4, 4, (0, 0, 0))).decode() + """</binary>
</FictionBook>
"""

MIXED_BODY = HEADER + """
<description>
 <title-info>
  <author><first-name>Тарас</first-name><last-name>Шевченко</last-name></author>
  <book-title>Заповіт і різні мови</book-title>
  <lang>uk</lang>
 </title-info>
</description>
<body>
 <section>
  <title><p>Заповіт</p></title>
  <poem><stanza>
   <v>Як умру, то поховайте</v>
   <v>Мене на могилі,</v>
   <v>Серед степу широкого,</v>
   <v>На Вкраїні милій,</v>
  </stanza></poem>
  <p>Ґанок, їжак, єнот, іній.</p>
 </section>
 <section>
  <title><p>Ἑλληνικά · 中文 · Emoji</p></title>
  <p>Ἐν ἀρχῇ ἦν ὁ λόγος, καὶ ὁ λόγος ἦν πρὸς τὸν θεόν.</p>
  <p>學而時習之，不亦說乎？</p>
  <p>Decomposed: й vs precomposed: й. Astral: 📚 𝔘𝔫𝔦𝔠𝔬𝔡𝔢.</p>
 </section>
</body>
</FictionBook>
"""

HE_BODY = HEADER + """
<description><title-info><book-title>בראשית</book-title><lang>he</lang></title-info></description>
<body>
 <section><title><p>בראשית א</p></title>
  <p>בְּרֵאשִׁית בָּרָא אֱלֹהִים אֵת הַשָּׁמַיִם וְאֵת הָאָרֶץ.</p>
 </section>
</body>
</FictionBook>
"""


def write(path, text, encoding, declared):
    document = f'<?xml version="1.0" encoding="{declared}"?>\n' + text
    data = document.encode(encoding, errors="xmlcharrefreplace")
    path.write_bytes(data)


def main():
    ROOT.mkdir(parents=True, exist_ok=True)
    BROKEN.mkdir(parents=True, exist_ok=True)

    write(ROOT / "ru-pushkin.fb2", RU_BODY, "utf-8", "UTF-8")
    (ROOT / "encodings").mkdir(exist_ok=True)
    for encoding, declared, suffix in [
        ("cp1251", "windows-1251", "cp1251"),
        ("koi8_r", "KOI8-R", "koi8r"),
        ("cp866", "IBM866", "cp866"),
        ("iso8859_5", "ISO-8859-5", "iso88595"),
        ("utf-16", "UTF-16", "utf16"),
    ]:
        write(ROOT / "encodings" / f"ru-pushkin.{suffix}.fb2", RU_BODY, encoding, declared)

    write(ROOT / "en-alice.fb2", EN_BODY, "utf-8", "UTF-8")
    write(ROOT / "uk-mixed-scripts.fb2", MIXED_BODY, "utf-8", "UTF-8")
    write(ROOT / "he-rtl.fb2", HE_BODY, "utf-8", "UTF-8")

    # A real .fb2.zip made by an independent ZIP implementation.
    with zipfile.ZipFile(ROOT / "ru-pushkin.fb2.zip", "w", zipfile.ZIP_DEFLATED) as archive:
        archive.write(ROOT / "ru-pushkin.fb2", "Капитанская дочка.fb2")

    # Declares UTF-8 but is really windows-1251.
    (BROKEN / "wrong-declaration.fb2").write_bytes(
        ('<?xml version="1.0" encoding="UTF-8"?>\n' + RU_BODY).encode("cp1251", errors="xmlcharrefreplace"))
    # Bare ampersand and an HTML-only entity.
    unescaped = HEADER + """<description><title-info><book-title>Amp</book-title><lang>en</lang></title-info></description>
<body><section><p>Tom & Jerry&nbsp;forever &mdash; R&D.</p></section></body></FictionBook>"""
    write(BROKEN / "unescaped-amp.fb2", unescaped, "utf-8", "UTF-8")
    # Truncated half-way.
    full = ('<?xml version="1.0" encoding="UTF-8"?>\n' + RU_BODY).encode()
    (BROKEN / "truncated.fb2").write_bytes(full[: len(full) // 2])
    # Undecodable base64 and a binary that is not an image.
    bad = HEADER + """<description><title-info><book-title>Bad images</book-title><lang>en</lang>
<coverpage><image l:href="#junk"/></coverpage></title-info></description>
<body><section><p>Text survives.</p><image l:href="#text"/></section></body>
<binary id="junk" content-type="image/jpeg">!!!!</binary>
<binary id="text" content-type="image/png">""" + base64.b64encode(b"this is not an image").decode() + """</binary>
</FictionBook>"""
    write(BROKEN / "bad-base64.fb2", bad, "utf-8", "UTF-8")
    # External entity (XXE) pointing at a local file.
    xxe = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE FictionBook [<!ENTITY xxe SYSTEM "file:///etc/hosts">]>
""" + HEADER + """<description><title-info><book-title>XXE</book-title><lang>en</lang></title-info></description>
<body><section><p>Before &xxe; after.</p></section></body></FictionBook>"""
    (BROKEN / "xxe.fb2").write_text(xxe, encoding="utf-8")
    (BROKEN / "not-fb2.fb2").write_text("<?xml version=\"1.0\"?>\n<html><body><p>hi</p></body></html>\n")


if __name__ == "__main__":
    main()
