# tlaplus-ts-mode

An Emacs major mode for TLA+ with Tree-sitter highlighting, an Imenu index of module declarations, definition jumps, and comment editing commands.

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
           :files ("tlaplus-ts-mode.el")))
```

Optionally add `:pin` with the full SHA of a tested release commit to keep the same version across machines.

### Other Emacs setups

Run `M-x package-install-file` and choose a downloaded copy of `tlaplus-ts-mode.el`. To load the mode from a local clone, add its directory to your init file.

```elisp
(add-to-list 'load-path "/path/to/tlaplus-ts-mode")
(require 'tlaplus-ts-mode)
```

The mode activates automatically for `.tla` files.

## Use

- `M-x imenu` lists module-level definitions, constants, variables, and imports.
- `M-x xref-find-definitions` jumps to named operators and functions in the current module, including local `LET` definitions. It also opens module names in `EXTENDS` and `INSTANCE`.
- `M-x tlaplus-comment-box` boxes the selected text. Customize `tlaplus-ts-mode-comment-box-width` to set both the box width and the default paragraph fill width. The default box is 77 columns wide. Use `M-x tlaplus-remove-comment-box` inside a box to remove it.
- `M-x tlaplus-remove-pluscal-translation` removes generated PlusCal translation blocks from the current buffer.

Customize `tlaplus-ts-mode-module-search-path` or set `TLA_LIBRARY` for additional module directories. Set `TLA2TOOLS_JAR` to the path to `tla2tools.jar` to open bundled standard modules.

## Run the tests

With the TLA+ grammar installed, run this from the repository root.

```sh
emacs -Q --batch -L . -l tlaplus-ts-mode-tests -f ert-run-tests-batch-and-exit
```

If the grammar is in a custom directory, add it to `treesit-extra-load-path` before loading the tests. The test for standard modules in a JAR uses `zip` and `unzip`.

## License

GPL-3.0-or-later. The Tree-sitter setup and highlighting were adapted from Raven Hallsby's `tlaplus-mode`, which credits earlier modes by Carl Thuringer and Christian Barthel. [License text](LICENSE) · [Upstream project](https://github.com/KarlJoad/tlaplus-mode)
