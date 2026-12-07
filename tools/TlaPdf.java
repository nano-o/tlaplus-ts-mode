import static java.nio.charset.StandardCharsets.UTF_8;

import java.io.BufferedWriter;
import java.io.IOException;
import java.io.OutputStreamWriter;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;
import java.util.zip.GZIPOutputStream;

import tla2tex.BuiltInSymbols;
import tla2tex.CommentToken;
import tla2tex.FileCharReader;
import tla2tex.Token;
import tla2tex.TokenizeSpec;

class TlaPdf {
    private record LineRange(int first, int last) {} // One-based, inclusive.

    // TLATeX's -number option identifies the source row. Standalone comments
    // and vertical space begin separate blocks, even when they have no number.
    private static final String NUMBERED_ROW =
            "^([ \t]*\\\\@x\\{)\\\\makebox\\[0pt\\]\\[r\\]\\{\\\\scriptsize (\\d+)\\\\hspace\\{1em\\}\\}";
    private static final Pattern ROW_NUMBER = Pattern.compile(NUMBERED_ROW, Pattern.MULTILINE);
    private static final Pattern MAP_BOUNDARY = Pattern.compile(
            NUMBERED_ROW + "|^\\\\(?:@pvspace\\{|multivspace\\{|begin\\{lcom\\}|"
            + "end\\{document\\}|pcalsymbolstrue|pcalshadingfalse|setboolean\\{shading\\})");

    public static void main(String[] args) throws IOException {
        String module = args[1];
        if (args[0].equals("--publish-synctex")) {
            publishSyncTex(Path.of(module + ".synctex"), Path.of(module + ".synctex.gz"), module + ".tex");
            return;
        }
        Path source = Path.of(args[0]);
        Path texFile = Path.of(module + ".tex");
        String tex = Files.readString(texFile);
        writeLineMap(source, tex, Path.of(module + ".tla-map"));
        Files.writeString(texFile, ROW_NUMBER.matcher(tex).replaceAll("$1"));
    }

    private static void writeLineMap(Path source, String tex, Path mapFile) throws IOException {
        var rows = tex.lines().toList();
        Token[][] tokens = tokenize(source);
        var comments = new ArrayList<LineRange>();
        int previous = 0;
        try (var map = Files.newBufferedWriter(mapFile)) {
            for (int i = 0; i < rows.size(); i++) {
                String row = rows.get(i);
                var numbered = ROW_NUMBER.matcher(row);
                if (numbered.find()) {
                    int sourceLine = Integer.parseInt(numbered.group(2));
                    writeCommentMappings(tokens, previous, sourceLine - 1, comments, map);
                    comments.clear();
                    int past = i + 1;
                    while (past < rows.size() && !MAP_BOUNDARY.matcher(rows.get(past)).find()) {
                        past++;
                    }
                    writeMapping(map, new LineRange(sourceLine, sourceLine),
                            new LineRange(codeAnchor(rows, i, past) + 1, past));
                    previous = sourceLine;
                    i = past - 1;
                } else if (row.startsWith("\\begin{lcom}")) {
                    int first = i + 1;
                    while (i < rows.size() && !rows.get(i).startsWith("\\end{lcom}")) {
                        i++;
                    }
                    comments.add(new LineRange(first + 1, i + 1));
                }
            }
            writeCommentMappings(tokens, previous, tokens.length, comments, map);
        }
    }

    private static int codeAnchor(List<String> rows, int first, int past) {
        // TeX constructs a box only after reading the whole \@x argument.
        // Querying the start of an argument wrapped by TLATeX can hit the
        // preceding PDF row. For a comment-only row, target the comment text.
        String start = ROW_NUMBER.matcher(rows.get(first)).replaceFirst("$1").strip();
        if (start.equals("\\@x{}%") && first + 2 < past && rows.get(first + 1).startsWith("\\@y{")) {
            return first + 2;
        }
        for (int i = first; i < past; i++) {
            if (rows.get(i).endsWith("}%")) {
                return i;
            }
        }
        return first;
    }

    private static Token[][] tokenize(Path source) {
        BuiltInSymbols.Initialize();
        var reader = new FileCharReader(source.toString());
        try {
            Token[][] tokens = TokenizeSpec.Tokenize(reader, TokenizeSpec.MODULE);
            TokenizeSpec.FixPlusCal(tokens, false);
            CommentToken.ProcessComments(tokens);
            return tokens;
        } finally {
            reader.close();
        }
    }

    // Numbered rows bound each group of comment paragraphs. Use TLATeX's
    // comment token types to distinguish adjacent paragraphs within that group.
    private static void writeCommentMappings(Token[][] tokens, int first, int past,
            List<LineRange> comments, BufferedWriter map) throws IOException {
        if (comments.isEmpty()) {
            return;
        }
        var spans = new ArrayList<LineRange>();
        for (int i = first; i < past; i++) {
            if (tokens[i].length == 0) {
                continue;
            }
            int start = i;
            Token token = tokens[i][0];
            if (token.type == Token.PROLOG || token.type == Token.EPILOG) {
                while (i + 1 < past && (tokens[i + 1].length == 0 || tokens[i + 1][0].type == token.type)) {
                    i++;
                }
            } else if (token instanceof CommentToken comment && comment.subtype == CommentToken.PAR) {
                while (i + 1 < past && (tokens[i + 1].length == 0
                        || tokens[i + 1][0] instanceof CommentToken next && next.subtype == CommentToken.PAR)) {
                    i++;
                }
            } else if (token instanceof CommentToken comment && comment.subtype == CommentToken.BEGIN_MULTI) {
                while (i + 1 < past && tokens[i + 1].length == 1
                        && tokens[i + 1][0] instanceof CommentToken next && next.aboveAlign.line == start) {
                    i++;
                }
                if (start == i) {
                    continue;
                }
            } else {
                continue;
            }
            int last = i;
            while (last > start && tokens[last].length == 0) {
                last--;
            }
            spans.add(new LineRange(start + 1, last + 1));
        }
        // Skip gaps that cannot be matched unambiguously, such as omitted
        // comments or custom LaTeX embedded in a comment.
        if (spans.size() == comments.size()) {
            for (int i = 0; i < spans.size(); i++) {
                writeMapping(map, spans.get(i), comments.get(i));
            }
        }
    }

    private static void writeMapping(BufferedWriter map, LineRange source, LineRange tex) throws IOException {
        map.write(source.first() + "\t" + source.last() + "\t" + tex.first() + "\t" + tex.last() + "\n");
    }

    private static void publishSyncTex(Path raw, Path compressed, String publishedTex) throws IOException {
        // pdfTeX records the temporary build path. Give the input its published
        // name and keep SyncTeX's byte offsets between anchors valid.
        try (var input = Files.newBufferedReader(raw);
                var gzip = new GZIPOutputStream(Files.newOutputStream(compressed));
                var output = new BufferedWriter(new OutputStreamWriter(gzip, UTF_8))) {
            long delta = 0;
            String line;
            while ((line = input.readLine()) != null) {
                String replacement = line;
                if (line.startsWith("Input:1:")) {
                    replacement = "Input:1:" + publishedTex;
                    delta += replacement.getBytes(UTF_8).length - line.getBytes(UTF_8).length;
                } else if (delta != 0 && line.startsWith("!")) {
                    replacement = "!" + (Long.parseLong(line.substring(1)) + delta);
                    delta = replacement.length() - line.length();
                }
                output.write(replacement);
                output.write('\n');
            }
        }
    }
}
