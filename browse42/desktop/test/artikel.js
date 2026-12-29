'use strict';
// Ein Artikel mit allem, was der Lesemodus aushalten muss. Benutzt von den Tests für Computer.
const satz = 'Die Antwort auf die Frage nach dem Leben, dem Universum und dem ganzen Rest lautet zweiundvierzig, und sie wurde nach langem Rechnen gefunden. ';
exports.artikel = (img = '/bild.png') => `<nav><a href="/">Start</a> <a href="/abo">Abo</a></nav><aside><p>Werbung: ${'Jetzt kaufen! '.repeat(20)}</p></aside>
<article><h1>Warum ausgerechnet 42?</h1><p class="byline">Von Arthur Dent</p>
<p id="eins" onclick="document.title='böse'">${satz.repeat(3)}Hier steht ein <a href="/zwei">Link zur zweiten Seite</a>.[1]</p><h2>Der Rechner</h2><p>${satz.repeat(4)}</p>
<figure><img src="${img}" width="1200" height="400" alt="Ein Bild"><figcaption>Der Rechner von außen</figcaption></figure>
<ul><li>Erstens: ${satz}</li><li>Zweitens: ${satz}</li></ul><blockquote><p>${satz}</p></blockquote><h2>Und nun?</h2>${`<p>${satz.repeat(5)}</p>`.repeat(6)}</article><footer>Impressum</footer>`;
