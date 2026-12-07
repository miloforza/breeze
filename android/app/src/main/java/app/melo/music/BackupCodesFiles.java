package app.melo.music;

import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.graphics.pdf.PdfDocument;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;

/** 0.6.53: the PDF and TXT versions of a backup-code sheet. The app's web layer writes the (translated) lines. */
final class BackupCodesFiles {
    static final int PAGE_WIDTH = 595; // A4 in points
    static final int PAGE_HEIGHT = 842;
    static final int MARGIN = 64;
    private static final int MAX_LINES = 40;

    private BackupCodesFiles() { }

    static List<String> lines(JSONArray raw) {
        List<String> out = new ArrayList<>();
        if (raw == null) return out;
        for (int i = 0; i < raw.length() && out.size() < MAX_LINES; i++) {
            String line = raw.optString(i, "").replaceAll("[\\u0000-\\u0009\\u000b-\\u001f]", " ");
            out.add(line.length() > 300 ? line.substring(0, 300) : line);
        }
        return out;
    }

    /** "1. K7NP4-X2MQ8" and "1. K7NP4-X2MQ8 (used)" are the code lines; they get the large monospace font. */
    static boolean isCodeLine(String line) {
        return line.matches("^\\d{1,2}\\. [2-9A-HJ-NP-Z]{5}-[2-9A-HJ-NP-Z]{5}.*$");
    }

    static byte[] text(List<String> lines) {
        return (String.join("\n", lines) + "\n").getBytes(StandardCharsets.UTF_8);
    }

    /** Splits a line into pieces no wider than maxWidth, breaking at spaces where it can. */
    static List<String> wrap(String line, Paint paint, float maxWidth) {
        List<String> out = new ArrayList<>();
        if (line.isEmpty()) { out.add(""); return out; }
        String rest = line;
        while (!rest.isEmpty()) {
            int fit = paint.breakText(rest, true, maxWidth, null);
            if (fit <= 0) fit = 1;
            if (fit < rest.length()) {
                int space = rest.lastIndexOf(' ', fit);
                if (space > 0) fit = space;
            }
            out.add(rest.substring(0, fit).trim());
            rest = rest.substring(fit).trim();
        }
        return out;
    }

    static byte[] pdf(List<String> lines) throws Exception {
        PdfDocument document = new PdfDocument();
        try {
            PdfDocument.Page page = document.startPage(new PdfDocument.PageInfo.Builder(PAGE_WIDTH, PAGE_HEIGHT, 1).create());
            Canvas canvas = page.getCanvas();
            Paint title = paint(20, Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD), Color.rgb(11, 14, 19));
            Paint body = paint(11, Typeface.SANS_SERIF, Color.rgb(60, 70, 85));
            Paint code = paint(17, Typeface.create(Typeface.MONOSPACE, Typeface.BOLD), Color.rgb(11, 14, 19));
            float width = PAGE_WIDTH - 2f * MARGIN;
            float y = MARGIN + 8;
            for (int i = 0; i < lines.size(); i++) {
                String line = lines.get(i);
                Paint p = i == 0 ? title : isCodeLine(line) ? code : body;
                float step = i == 0 ? 30 : isCodeLine(line) ? 27 : 17;
                if (line.isEmpty()) { y += 10; continue; }
                for (String piece : wrap(line, p, width)) {
                    if (y > PAGE_HEIGHT - MARGIN) break;
                    canvas.drawText(piece, MARGIN, y, p);
                    y += step;
                }
            }
            document.finishPage(page);
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            document.writeTo(out);
            return out.toByteArray();
        } finally {
            document.close();
        }
    }

    private static Paint paint(float size, Typeface face, int color) {
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        p.setTextSize(size);
        p.setTypeface(face);
        p.setColor(color);
        return p;
    }
}
