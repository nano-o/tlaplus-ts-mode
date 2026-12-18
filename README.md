# tlaplus-ts-mode

An Emacs major mode for TLA+ with Tree-sitter highlighting, an Imenu index of module declarations, definition jumps, comment editing commands, and optional navigation between a specification and its typeset PDF.

## Install

Use Emacs 29.1 or newer built with Tree-sitter support. To register the TLA+ grammar, add this to your Emacs configuration.

```elisp
(with-eval-after-load 'treesit
  (add-to-list 'treesit-language-source-alist
               '(tlaplus "https://github.com/tlaplus-community/tree-sitter-tlaplus")))
```

Run `M-x treesit-install-language-grammar` and select `tlaplus`. The installer uses Git and a C compiler. Choose a directory Emacs searches for grammars. Restart Emacs after replacing a grammar that is already loaded.

### Doom Emacs

Add this to `packages.el`, then run `doom sync` and restart Emacs.

```elisp
(package! tlaplus-ts-mode
  :recipe (:host github
           :repo "nano-o/tlaplus-ts-mode"
           :files ("tlaplus-ts-mode.el" "tlaplus-pdf.el"
                   ("tools" "tools/*"))))
```

Optionally add `:pin` with the full SHA of a tested release commit to keep the same version across machines.

### Other Emacs setups

To install from a local clone, keep the Elisp files and the `tools/` directory together. Add the clone to your init file.

```elisp
(add-to-list 'load-path "/path/to/tlaplus-ts-mode")
(require 'tlaplus-ts-mode)
```

The mode activates automatically for `.tla` files. For an editing-only installation, you can also use `M-x package-install-file` with `tlaplus-ts-mode.el`.

## Use

- `M-x imenu` lists module-level definitions, constants, variables, and imports.
- `M-x xref-find-definitions` jumps to the definition of the name at point: an operator, function, theorem, named instance, constant, or variable. It looks in the current module, including local `LET` definitions, then in the modules it extends or instantiates, and in the modules those extend or instantiate in turn. `LOCAL` definitions and `LOCAL INSTANCE` imports are not visible from extending modules. Unsaved edits in a buffer visiting an imported module count.
- On a module name in `EXTENDS` or `INSTANCE`, `M-x xref-find-definitions` opens that module.
- `M-x tlaplus-comment-box` boxes the selected text as it stands, without filling it, and refuses if a line is too wide for the box. With no selection, it fills and boxes the paragraph at point, the lines around point up to blank lines. If every line of that paragraph is a `\*` line comment, the comment markers are dropped. Customize `tlaplus-ts-mode-comment-box-width` to set both the box width and the default paragraph fill width. The default box is 77 columns wide.
- To edit a box, run `M-x tlaplus-remove-comment-box` inside it. Edit the text, then run `M-x tlaplus-comment-box` with point in that text and no active selection. It fills all paragraphs to the available width and restores the box. An active selection takes precedence.
- `M-x tlaplus-remove-pluscal-translation` removes generated PlusCal translation blocks from the current buffer.

Customize `tlaplus-ts-mode-module-search-path` or set `TLA_LIBRARY` for additional module directories. Set `TLA2TOOLS_JAR` to the path to `tla2tools.jar` to open bundled standard modules.

## Jump between a module and its PDF

### Quick start for a new project

Install a JDK (17 or newer) and a TeX distribution with `pdflatex`. Download `tla2tools.jar` from the [TLA+ tools releases](https://github.com/tlaplus/tlaplus/releases). For navigation inside Emacs, install [PDF Tools](https://github.com/vedang/pdf-tools) and enable `pdf-view-mode` for PDFs.

From a directory containing `Foo.tla`, run the helper from the mode checkout. The module can also be passed by absolute path.

```sh
export TLA2TOOLS_JAR=/path/to/tla2tools.jar
/path/to/tlaplus-ts-mode/tools/tlaplus-pdf-build Foo.tla
```

The helper creates four files next to the module under `pdf/`. `Foo.pdf` is the typeset document. `Foo.synctex.gz` connects positions in the PDF to lines in the retained `Foo.tex`. `Foo.tla-map` connects those TeX lines to `Foo.tla`.

In `Foo.tla`, run **`M-x tlaplus-pdf-view`** on a formula to show and highlight it. In `pdf/Foo.pdf`, **Ctrl-left-click** a formula to return to its source. Double-click and Ctrl-right-click also work, including when you open the PDF first. Reflowed comments jump to the start of the mapped comment block. The command offers to save and rebuild when the source has changed. To build for the first time directly from Emacs, make `TLA2TOOLS_JAR`, Java, and `pdflatex` available to the Emacs process.

For Doom's `SPC m v` shortcut, add this to `config.el`.

```elisp
(after! tlaplus-ts-mode
  (map! :map tlaplus-ts-mode-map :localleader
        :desc "View typeset row" "v" #'tlaplus-pdf-view))
```

### Using an existing build

If your build produces the four files above, the mode can use them directly. To add a target to a Makefile, delegate the build to the helper.

```make
TLAPLUS_PDF_BUILD ?= /path/to/tlaplus-ts-mode/tools/tlaplus-pdf-build

pdf/%.pdf: %.tla
	"$(TLAPLUS_PDF_BUILD)" "$<"
```

To have Emacs run that target whenever it needs to regenerate the PDF or a missing companion file, set `tlaplus-pdf-build-command` for the project. The function returns the program and its arguments, and the command runs in the module's directory.

```elisp
(setq tlaplus-pdf-build-command
      (lambda (_source pdf)
        (list "make" "-B" "--" (file-relative-name pdf))))
```

For a custom typesetter, compile the final `Foo.tex` with `pdflatex -synctex=1 Foo.tex` to create the PDF and its compressed SyncTeX index. To create the TLA+ map, run TLATeX with `-number` so each numbered row identifies its source line. The helper reads those markers after generating the TeX, records the line ranges, then removes the visible line numbers before compiling the PDF. See [TlaPdf.java](tools/TlaPdf.java).

Write `pdf/Foo.tla-map` as one tab-separated record per mapped source range, with four decimal integers and no header. The columns are the first and last TLA+ lines followed by the first and last generated TeX lines. Both ranges are one-based and inclusive.

```text
12	12	148	149
```

This record sends source line 12 to TeX line 148. A PDF click that SyncTeX resolves to TeX line 148 or 149 jumps to source line 12. Use the final TeX line numbers after pagination and other transformations. Choose the first TeX line that SyncTeX resolves to the rendered row, and omit lines with no typeset content. For reflowed paragraphs, map the whole source paragraph to its rendered TeX range. Keep the input filename in the SyncTeX index resolvable to the published `pdf/Foo.tex`.

## Run the tests

With the TLA+ grammar installed, run this from the repository root.

```sh
emacs -Q --batch -L . -l tlaplus-ts-mode-tests -l tlaplus-pdf-tests -f ert-run-tests-batch-and-exit
```

If the grammar is in a custom directory, add it to `treesit-extra-load-path` before loading the tests. The test for standard modules in a JAR uses `zip` and `unzip`.

With the PDF build prerequisites above and the `synctex` command installed, run `tests/tlaplus-pdf-build-test.sh` to exercise the standalone builder and both navigation directions on a fresh module.

## License

GPL-3.0-or-later. The Tree-sitter setup and highlighting were adapted from Raven Hallsby's `tlaplus-mode`, which credits earlier modes by Carl Thuringer and Christian Barthel. [License text](LICENSE) · [Upstream project](https://github.com/KarlJoad/tlaplus-mode)
