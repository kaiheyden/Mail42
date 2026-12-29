import isProbablyReaderable from '@mozilla/readability/Readability-readerable.js';
// Nur Seiten mit einem Artikel, nicht die Startseite einer Zeitung.
export const run = () => location.pathname !== '/' && document.contentType === 'text/html' && isProbablyReaderable(document);
