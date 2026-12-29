package android.print;

import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import java.io.File;
import java.util.function.Consumer;

/** Schreibt eine Seite ohne Druckdialog als PDF. Liegt in diesem Paket, weil die Rückmeldungen von Android nur hier erreichbar sind. */
public final class PdfFile {
    private PdfFile() {}
    /** done bekommt true, wenn die Datei fertig ist. */
    public static void write(PrintDocumentAdapter adapter, PrintAttributes attributes, File file, Consumer<Boolean> done) {
        adapter.onStart();
        adapter.onLayout(null, attributes, new CancellationSignal(), new PrintDocumentAdapter.LayoutResultCallback() {
            @Override public void onLayoutFinished(PrintDocumentInfo info, boolean changed) {
                final ParcelFileDescriptor fd;
                try { fd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_WRITE | ParcelFileDescriptor.MODE_CREATE | ParcelFileDescriptor.MODE_TRUNCATE); } catch (Exception e) { done.accept(false); return; }
                adapter.onWrite(new PageRange[] { PageRange.ALL_PAGES }, fd, new CancellationSignal(), new PrintDocumentAdapter.WriteResultCallback() {
                    private void end(boolean ok) { try { fd.close(); } catch (Exception ignored) { } adapter.onFinish(); done.accept(ok); }
                    @Override public void onWriteFinished(PageRange[] pages) { end(pages.length > 0); }
                    @Override public void onWriteFailed(CharSequence error) { end(false); }
                    @Override public void onWriteCancelled() { end(false); }
                });
            }
            @Override public void onLayoutFailed(CharSequence error) { done.accept(false); }
            @Override public void onLayoutCancelled() { done.accept(false); }
        }, new Bundle());
    }
}
