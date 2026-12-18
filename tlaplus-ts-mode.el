;;; tlaplus-ts-mode.el --- Edit TLA+ specifications -*- lexical-binding: t; -*-
;;
;; Copyright (C) 2025 Giuliano Losa
;; Portions copyright (C) 2024 Raven Hallsby
;; Portions copyright (C) 2021 Carl Thuringer
;;
;; Author: Giuliano Losa
;; Created: November 16, 2025
;; Modified: December 13, 2026
;; Version: 0.0.1
;; Keywords: languages
;; Package-Requires: ((emacs "29.1"))
;; SPDX-License-Identifier: GPL-3.0-or-later
;;
;; This program is free software: you can redistribute it and/or modify it
;; under the terms of the GNU General Public License as published by the Free
;; Software Foundation, either version 3 of the License, or (at your option)
;; any later version.
;;
;; This program is distributed in the hope that it will be useful, but WITHOUT
;; ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
;; FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
;; more details.
;;
;; You should have received a copy of the GNU General Public License along
;; with this program.  If not, see <https://www.gnu.org/licenses/>.
;;
;;; Commentary:
;;
;; Tree-sitter font-locking was adapted from Raven Hallsby's tlaplus-mode
;; in November 2025.  The mode has since gained its own navigation and
;; comment-editing commands.
;; https://github.com/KarlJoad/tlaplus-mode
;;
;;; Code:

(require 'treesit)
(require 'imenu)
(require 'xref)
(require 'cl-lib)
(declare-function archive-zip-extract "arc-mode" (archive name))

(defgroup tlaplus-ts-mode nil
  "Editing TLA+ specifications."
  :group 'languages)

(defcustom tlaplus-ts-mode-module-search-path nil
  "Additional directories or tools JARs used to find TLA+ modules.
Search the current directory and its parents up to the Git root first,
then these paths and TLA_LIBRARY.  Relative paths are relative to the
current buffer's directory.  Standard modules can also be read from a
tla2tools.jar in those directories, or the TLA2TOOLS_JAR environment path."
  :type '(repeat (choice directory file))
  :group 'tlaplus-ts-mode)

(defconst tlaplus-ts-mode--comment-box-margin 6
  "Columns occupied by the left and right comment-box delimiters and spaces.")

(defun tlaplus-ts-mode--comment-fill-column (width)
  (max 1 (- width tlaplus-ts-mode--comment-box-margin)))

(defun tlaplus-ts-mode--set-comment-box-width (symbol width)
  (let ((previous (and (default-boundp symbol) (default-value symbol))))
    (set-default-toplevel-value symbol width)
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (and (derived-mode-p 'tlaplus-ts-mode)
                   (not (assq 'fill-column file-local-variables-alist))
                   (not (assq 'fill-column dir-local-variables-alist))
                   (or (not (local-variable-p 'fill-column))
                       (and (integerp previous)
                            (equal fill-column
                                   (tlaplus-ts-mode--comment-fill-column previous)))))
          (setq-local fill-column (tlaplus-ts-mode--comment-fill-column width)))))))

(defcustom tlaplus-ts-mode-comment-box-width 77
  "Default width in columns for a TLA+ comment box, including its borders.
The default matches the TLA+ Toolbox right margin.  The mode's default
prose fill column leaves room for the comment-box delimiters and spaces."
  :type 'integer
  :set #'tlaplus-ts-mode--set-comment-box-width
  :group 'tlaplus-ts-mode)

(defvar tlaplus-ts-mode-syntax-table
  (let ((table (make-syntax-table)))
    (modify-syntax-entry ?_ "_" table)
    (modify-syntax-entry ?\( "()1n" table)
    (modify-syntax-entry ?* ". 23n" table)
    (modify-syntax-entry ?\) ")(4n" table)
    (modify-syntax-entry ?\n "> b" table)
    table)
  "Syntax table supporting nested TLA+ block comments.")

(defconst tlaplus-ts-mode--syntax-propertize
  (syntax-propertize-rules
   ;; Keep backslash's escape syntax in strings and for TLA+ operators.
   ;; Outside strings and comments, a backslash before * starts a line comment.
   ((concat "\\(" (regexp-quote "\\") "\\)\\*")
    (1 (unless (save-excursion
                 (nth 8 (syntax-ppss (match-beginning 1))))
         (string-to-syntax "< b")))))
  "Function marking TLA+ line comments for syntax parsing.")

(defvar tlaplus-ts-mode-treesit-font-lock-feature-list
  '((comment definition)
    (keyword string)
    (constant number declaration)
    ())
  "Features enabled at each tree-sitter font-lock level.")

(defun tlaplus-ts-mode--font-lock-settings ()
  "Tree-sitter font-lock settings."
  (treesit-font-lock-rules
   ;; Highlight comments
   :language 'tlaplus
   :override 'keep
   :feature 'comment
   `(((block_comment_text) @font-lock-comment-face)
     (comment) @font-lock-comment-face
     (extramodular_text) @font-lock-comment-face
     (block_comment "(*" @font-lock-comment-delimiter-face)
     (block_comment "*)" @font-lock-comment-delimiter-face))

   ;; Font-lock rules are applied sequentially, so later rules can override
   ;; earlier faces to "undo" comment styling where needed.
   ;; Keep PlusCal algorithms in the default face even though they live in
   ;; block comments.
   :language 'tlaplus
   :override t
   :feature 'comment
   `(((block_comment (pcal_algorithm)) @default))

   ;; Reapply comment face after the PlusCal override.
   :language 'tlaplus
   :override t
   :feature 'comment
   `(((comment) @font-lock-comment-face)
     ((block_comment_text) @font-lock-comment-face)
     ((block_comment "(*" @font-lock-comment-delimiter-face))
     ((block_comment "*)" @font-lock-comment-delimiter-face)))

   ;; Definition names, including symbolic operators and functions.
   :language 'tlaplus
   :override t
   :feature 'definition
   '((operator_definition name: (_) @font-lock-function-name-face)
     (function_definition name: (_) @font-lock-function-name-face)
     (theorem name: (identifier) @font-lock-function-name-face))

   :language 'tlaplus
   :override 'keep
   :feature 'keyword
   '(["MODULE" "EXTENDS" "CONSTANT" "CONSTANTS" "VARIABLE" "VARIABLES"
      "RECURSIVE" "LOCAL" "INSTANCE" "WITH"
      "ASSUME" "ASSUMPTION" "AXIOM" "THEOREM" "LEMMA" "COROLLARY" "PROPOSITION"
      "PROOF" "BY" "OBVIOUS" "OMITTED" "DEF" "DEFS" "USE" "HIDE" "ONLY"
      "DEFINE" "SUFFICES" "HAVE" "TAKE" "WITNESS" "PICK" "CASE" "QED"
      "IF" "THEN" "ELSE" "LET" "IN" "CHOOSE" "EXCEPT" "OTHER"]
     @font-lock-keyword-face)

   :language 'tlaplus
   :override 'keep
   :feature 'string
   '((string) @font-lock-string-face)

   :language 'tlaplus
   :override 'keep
   :feature 'constant
   '((boolean) @font-lock-constant-face)

   :language 'tlaplus
   :override 'keep
   :feature 'number
   '([(nat_number) (real_number) (binary_number) (octal_number) (hex_number)]
     @font-lock-number-face)

   :language 'tlaplus
   :override 'keep
   :feature 'declaration
   '((module name: (identifier) @font-lock-type-face)
     (extends (identifier_ref) @font-lock-type-face)
     (constant_declaration (identifier) @font-lock-constant-face)
     (constant_declaration
      (operator_declaration name: (identifier) @font-lock-constant-face))
     (variable_declaration (identifier) @font-lock-variable-name-face))))

(defun tlaplus-ts-mode--declaration-names (node)
  "Return the name nodes declared or imported directly by NODE."
  (delq nil
        (mapcar (lambda (child)
                  (pcase (treesit-node-type child)
                    ((or "identifier" "identifier_ref") child)
                    ("operator_declaration"
                     (treesit-node-child-by-field-name child "name"))))
                (treesit-node-children node t))))

(defun tlaplus-ts-mode--operator-name (node)
  "Return the name node of an operator or function defined by NODE."
  (when (equal (treesit-node-type node) "local_definition")
    (setq node (treesit-node-child node 0 t)))
  (when (and node (member (treesit-node-type node)
                         '("operator_definition" "function_definition")))
    (treesit-node-child-by-field-name node "name")))

(defun tlaplus-ts-mode--imenu-create-index ()
  "Index module-level names in the current TLA+ buffer.
Group operators, constants, variables, and EXTENDS imports in source order.
Do not descend into expressions, proofs, comments, or nested modules."
  (save-excursion
    (save-restriction
      (widen)
      (when (treesit-parser-list)
        (let ((root (treesit-buffer-root-node 'tlaplus))
              (index (list (list "Operators") (list "Constants")
                           (list "Variables") (list "Imports"))))
          ;; An unfinished definition can make the whole module an ERROR
          ;; node.  Still index intact declarations directly inside it.
          (dolist (module (if (equal (treesit-node-type root) "ERROR")
                              (list root)
                            (treesit-node-children root t)))
            (when (member (treesit-node-type module) '("module" "ERROR"))
              (dolist (node (treesit-node-children module t))
                ;; LOCAL definitions still belong to the surrounding module.
                (when (equal (treesit-node-type node) "local_definition")
                  (setq node (car (treesit-node-children node t))))
                (when node
                  (let (group names)
                    (pcase (treesit-node-type node)
                      ((or "operator_definition" "function_definition")
                       (setq group "Operators"
                             names (list (tlaplus-ts-mode--operator-name node))))
                      ("constant_declaration"
                       (setq group "Constants"
                             names (tlaplus-ts-mode--declaration-names node)))
                      ("variable_declaration"
                       (setq group "Variables"
                             names (tlaplus-ts-mode--declaration-names node)))
                      ("extends"
                       (setq group "Imports"
                             names (tlaplus-ts-mode--declaration-names node))))
                    (dolist (name names)
                      (when (and name
                                 (not (treesit-node-check name 'has-error))
                                 (not (treesit-node-check name 'missing))
                                 (< (treesit-node-start name) (treesit-node-end name)))
                        (let ((section (assoc group index)))
                          (push (cons (treesit-node-text name t)
                                      (treesit-node-start name))
                                (cdr section))))))))))
          (delq nil (mapcar (lambda (section)
                              (when (cdr section)
                                (cons (car section) (nreverse (cdr section)))))
                            index)))))))

(defun tlaplus-ts-mode--module-at-point ()
  "Return the EXTENDS or INSTANCE module name at point, or nil."
  (when (treesit-parser-list)
    (let* ((node (treesit-node-at (point) 'tlaplus))
           (parent (and node (treesit-node-parent node))))
      (when (and parent
                 (equal (treesit-node-type node) "identifier_ref")
                 (<= (treesit-node-start node) (point) (treesit-node-end node))
                 (or (equal (treesit-node-type parent) "extends")
                     (and (equal (treesit-node-type parent) "instance")
                          (treesit-node-eq node (car (treesit-node-children parent t))))))
        (treesit-node-text node t)))))

(defun tlaplus-ts-mode--module-paths (&optional directory)
  "Return module search paths in precedence order.
Start from DIRECTORY, by default the current buffer's directory."
  (let* ((directory (file-name-as-directory
                     (expand-file-name (or directory
                                           (and buffer-file-name
                                                (file-name-directory buffer-file-name))
                                           default-directory))))
         (root (or (locate-dominating-file directory ".git") directory))
         (parent directory)
         directories)
    (while parent
      (push parent directories)
      (let ((next (file-name-directory (directory-file-name parent))))
        (setq parent (unless (or (equal parent root) (equal parent next)) next))))
    (delete-dups
     (mapcar (lambda (path) (expand-file-name path directory))
             (append (nreverse directories)
                     tlaplus-ts-mode-module-search-path
                     (split-string (or (getenv "TLA_LIBRARY") "") path-separator t)
                     (when-let* ((jar (getenv "TLA2TOOLS_JAR")))
                       (list jar)))))))

(defun tlaplus-ts-mode--local-module (name)
  "Find a nested module called NAME visible from point."
  (when (treesit-parser-list)
    (let ((node (treesit-node-at (point) 'tlaplus)))
      (catch 'found
        (while node
          (when (equal (treesit-node-type node) "module")
            (dolist (child (treesit-node-children node t))
              (when (equal (treesit-node-type child) "module")
                (let ((identifier (treesit-node-child-by-field-name child "name")))
                  (when (and identifier (equal name (treesit-node-text identifier t)))
                    (throw 'found (treesit-node-start identifier)))))))
          (setq node (treesit-node-parent node)))))))

(defun tlaplus-ts-mode--jar-module (jar name)
  "Return a read-only buffer for standard module NAME in JAR, or nil."
  (require 'arc-mode)
  (let* ((jar (file-truename jar))
         (buffer-name (format "*TLA+ %s (%s)*" name jar)))
    (or (get-buffer buffer-name)
        (with-temp-buffer
          (when (and (equal 0 (archive-zip-extract
                              jar (concat "tla2sany/StandardModules/" name ".tla")))
                     (> (buffer-size) 0))
            (let ((text (buffer-string))
                  (buffer (get-buffer-create buffer-name)))
              (with-current-buffer buffer
                (setq default-directory (file-name-directory jar))
                (insert text)
                (tlaplus-ts-mode)
                (goto-char (point-min))
                (set-buffer-modified-p nil)
                (setq buffer-read-only t))
              buffer))))))

(defun tlaplus-ts-mode--operator-reference-at-point ()
  "Return the unqualified operator reference node at point, if any."
  (when (treesit-parser-list)
    (let ((node (treesit-node-at (point) 'tlaplus)))
      ;; Accept point just after a name, including before an argument list.
      (when (and (> (point) (point-min))
                 (not (and (equal (treesit-node-type node) "identifier_ref")
                           (<= (treesit-node-start node) (point)))))
        (setq node (treesit-node-at (1- (point)) 'tlaplus)))
      (when (and (equal (treesit-node-type node) "identifier_ref")
                 (<= (treesit-node-start node) (point) (treesit-node-end node)))
        (let* ((parent (treesit-node-parent node))
               (callee (if (and (equal (treesit-node-type parent) "bound_op")
                                (equal (treesit-node-field-name node) "name"))
                           parent
                         node)))
          (unless (or (member (treesit-node-type parent)
                              '("extends" "instance" "subexpr_component"))
                      (and (equal (treesit-node-type parent) "record_value")
                           (not (treesit-node-eq node (treesit-node-child parent 0 t))))
                      (and (equal (treesit-node-type parent) "substitution")
                           (treesit-node-eq node (treesit-node-child parent 0 t)))
                      (and (equal (treesit-node-type (treesit-node-parent callee)) "prefixed_op")
                           (equal (treesit-node-field-name callee) "op"))
                      (equal (treesit-node-type (treesit-node-parent callee)) "subexpr_component"))
            node))))))

(defun tlaplus-ts-mode--binds-name-p (node name)
  "Return non-nil if NODE binds NAME as a parameter or quantified variable."
  (pcase (treesit-node-type node)
    ("identifier" (equal (treesit-node-text node t) name))
    ("operator_declaration"
     (tlaplus-ts-mode--binds-name-p (treesit-node-child-by-field-name node "name") name))
    ("quantifier_bound"
     (cl-some (lambda (child)
                (and (equal (treesit-node-field-name child) "intro")
                     (tlaplus-ts-mode--binds-name-p child name)))
              (treesit-node-children node t)))
    ("tuple_of_identifiers"
     (cl-some (lambda (child) (tlaplus-ts-mode--binds-name-p child name))
              (treesit-node-children node t)))))

(defun tlaplus-ts-mode--shadows-operator-p (scope child name)
  "Return non-nil if SCOPE binds NAME across its immediate child CHILD."
  (let ((type (treesit-node-type scope)))
    (and (member type '("operator_definition" "module_definition" "function_definition"
                        "bounded_quantification" "unbounded_quantification"
                        "choose" "function_literal" "set_filter" "set_map" "lambda"))
         (not (or (equal (treesit-node-type child) "quantifier_bound")
                  (and (equal type "choose") (equal (treesit-node-field-name child) "set"))))
         (cl-some (lambda (binding)
                    (and (or (equal type "lambda")
                             (equal (treesit-node-type binding) "quantifier_bound")
                             (member (treesit-node-field-name binding) '("parameter" "intro")))
                         (tlaplus-ts-mode--binds-name-p binding name)))
                  (treesit-node-children scope t)))))

(defun tlaplus-ts-mode--defined-names (node)
  "Return the name nodes defined by NODE, a unit of a module or a LET.
Cover operators, functions, named instances, theorems, constants and
variables, including LOCAL definitions."
  (when (equal (treesit-node-type node) "local_definition")
    (setq node (treesit-node-child node 0 t)))
  (pcase (and node (treesit-node-type node))
    ((or "operator_definition" "function_definition" "module_definition" "theorem")
     (when-let* ((name (treesit-node-child-by-field-name node "name")))
       (list name)))
    ((or "constant_declaration" "variable_declaration")
     (tlaplus-ts-mode--declaration-names node))))

(defun tlaplus-ts-mode--find-operator-name (nodes name)
  "Return the definition name matching NAME among NODES."
  (cl-some (lambda (node)
             (cl-find name (tlaplus-ts-mode--defined-names node)
                      :key (lambda (identifier) (treesit-node-text identifier t))
                      :test #'equal))
           nodes))

(defun tlaplus-ts-mode--operator-scope (&optional name)
  "Resolve NAME, defaulting to the operator at point, in the current module.
Return (definition NAME NODE) when the module or an enclosing LET
defines it at NODE, (module NAME MODULE) when it is free in MODULE and
may come from an imported module, and nil when no reference is at point
or a parameter or bound variable shadows it."
  (save-restriction
    (widen)
    (when-let* ((reference (tlaplus-ts-mode--operator-reference-at-point)))
      (let ((name (or name (treesit-node-text reference t)))
            (child reference)
            (scope (treesit-node-parent reference)))
        (catch 'definition
          (while scope
            (pcase (treesit-node-type scope)
              ("module"
               (throw 'definition
                      (let ((definition (tlaplus-ts-mode--find-operator-name
                                         (treesit-node-children scope t) name)))
                        (if definition
                            (list 'definition name definition)
                          (list 'module name scope)))))
              ("let_in"
               ;; LET definitions are visible in later definitions and in IN.
               ;; A RECURSIVE declaration also makes its operator visible earlier.
               (let* ((children (treesit-node-children scope t))
                      (earlier (cl-loop for node in children
                                        until (treesit-node-eq node child)
                                        collect node))
                      (recursive (cl-some
                                  (lambda (node)
                                    (and (equal (treesit-node-type node) "recursive_declaration")
                                         (cl-find name (tlaplus-ts-mode--declaration-names node)
                                                  :key (lambda (id) (treesit-node-text id t))
                                                  :test #'equal)))
                                  earlier)))
                 (when-let* ((definition (tlaplus-ts-mode--find-operator-name
                                          (if recursive children earlier) name)))
                   (throw 'definition (list 'definition name definition)))))
              (_ (when (tlaplus-ts-mode--shadows-operator-p scope child name)
                   (throw 'definition nil))))
            (setq child scope
                  scope (treesit-node-parent scope))))))))

(defun tlaplus-ts-mode--operator-definition (&optional name)
  "Find the definition of NAME in the current module.
NAME defaults to the operator at point."
  (pcase (tlaplus-ts-mode--operator-scope name)
    (`(definition ,_ ,node) node)))

;;; Definitions in imported modules

(defun tlaplus-ts-mode--module-source (name &optional directory)
  "Return the file or standard-module buffer of the module called NAME.
Search from DIRECTORY as `tlaplus-ts-mode--module-paths' does.  Return
nil if NAME is not a module name or no module of that name is found."
  (when (string-match-p (rx string-start (+ (any alnum "_")) string-end) name)
    (let ((paths (tlaplus-ts-mode--module-paths directory)))
      (or (cl-loop for path in paths
                   for candidate = (expand-file-name (concat name ".tla") path)
                   when (and (file-directory-p path) (file-readable-p candidate)
                             (not (file-directory-p candidate)))
                   return candidate)
          (cl-loop for path in paths
                   for jar = (if (file-directory-p path)
                                 (expand-file-name "tla2tools.jar" path)
                               path)
                   when (file-readable-p jar)
                   thereis (tlaplus-ts-mode--jar-module jar name))))))

(defun tlaplus-ts-mode--main-module (root)
  "Return the outermost module under ROOT, a parse tree of a whole file.
An unfinished edit can make the whole module an ERROR node; return
ROOT itself then."
  (if (equal (treesit-node-type root) "ERROR")
      root
    (cl-find-if (lambda (node) (member (treesit-node-type node) '("module" "ERROR")))
                (treesit-node-children root t))))

(defun tlaplus-ts-mode--module-imports (module &optional exported)
  "Return the names of the modules that MODULE extends or instantiates.
Keep source order and omit named instances, whose definitions are only
reachable with `!'.  With EXPORTED, also omit LOCAL INSTANCE, whose
definitions are not visible in modules that extend MODULE."
  (let (names)
    (dolist (node (treesit-node-children module t))
      (let ((local (equal (treesit-node-type node) "local_definition")))
        (when local
          (setq node (treesit-node-child node 0 t)))
        (pcase (and node (treesit-node-type node))
          ("extends"
           (dolist (identifier (treesit-node-children node t))
             (when (equal (treesit-node-type identifier) "identifier_ref")
               (push (treesit-node-text identifier t) names))))
          ("instance"
           (unless (and local exported)
             (when-let* ((identifier (treesit-node-child node 0 t)))
               (push (treesit-node-text identifier t) names)))))))
    (nreverse names)))

(defun tlaplus-ts-mode--index-module (module)
  "Index the names that MODULE exports, in the current buffer.
Return (DEFINITIONS . IMPORTS).  DEFINITIONS maps each name that MODULE
defines without LOCAL to (POSITION LINE COLUMN).  IMPORTS lists the
modules whose definitions MODULE passes on to modules that extend it."
  (let (definitions)
    (dolist (node (treesit-node-children module t))
      (unless (equal (treesit-node-type node) "local_definition")
        (dolist (identifier (tlaplus-ts-mode--defined-names node))
          (let ((position (treesit-node-start identifier)))
            (unless (assoc (treesit-node-text identifier t) definitions)
              (push (list (treesit-node-text identifier t)
                          position
                          (line-number-at-pos position t)
                          (save-excursion (goto-char position) (current-column)))
                    definitions))))))
    (cons (nreverse definitions)
          (tlaplus-ts-mode--module-imports module t))))

(defvar tlaplus-ts-mode--index-cache (make-hash-table :test #'equal)
  "Indexes of imported modules, keyed by file name or buffer.
Each value is (STAMP . INDEX); STAMP changes when the source does.")

(defun tlaplus-ts-mode--source-index (source)
  "Return the index of the module in SOURCE, a file name or a buffer.
Read a file from the buffer visiting it, if any, so that unsaved edits
count.  See `tlaplus-ts-mode--index-module' for the format."
  (let* ((buffer (if (bufferp source) source (find-buffer-visiting source)))
         (stamp (if buffer
                    (cons buffer (buffer-chars-modified-tick buffer))
                  (file-attribute-modification-time (file-attributes source))))
         (cached (gethash source tlaplus-ts-mode--index-cache)))
    (if (and cached (equal (car cached) stamp))
        (cdr cached)
      (let ((index
             (with-temp-buffer
               (if buffer
                   (insert (with-current-buffer buffer
                             (save-restriction
                               (widen)
                               (buffer-substring-no-properties (point-min) (point-max)))))
                 (insert-file-contents source))
               (when-let* ((module (tlaplus-ts-mode--main-module
                                    (treesit-parser-root-node
                                     (treesit-parser-create 'tlaplus)))))
                 (tlaplus-ts-mode--index-module module)))))
        (puthash source (cons stamp index) tlaplus-ts-mode--index-cache)
        index))))

(defun tlaplus-ts-mode--imported-location (name modules directory &optional seen)
  "Return the xref location where one of MODULES defines NAME, or nil.
Search the modules in order, each followed by the modules it extends or
instantiates without LOCAL, depth first.  Look for module files from
DIRECTORY.  SEEN holds the sources already searched."
  (let ((seen (or seen (make-hash-table :test #'equal))))
    (cl-loop
     for module in modules
     for source = (tlaplus-ts-mode--module-source module directory)
     thereis
     (when (and source (not (gethash source seen)))
       (puthash source t seen)
       (pcase-let* ((`(,definitions . ,imports) (tlaplus-ts-mode--source-index source))
                    (`(,position ,line ,column) (cdr (assoc name definitions)))
                    (buffer (if (bufferp source) source (find-buffer-visiting source))))
         (cond
          ((and position buffer) (xref-make-buffer-location buffer position))
          (position (xref-make-file-location source line column))
          (t (tlaplus-ts-mode--imported-location
              name imports
              (if (bufferp source)
                  (buffer-local-value 'default-directory source)
                (file-name-directory source))
              seen))))))))

(defun tlaplus-ts-mode--operator-location (&optional name)
  "Return the xref location of the definition of NAME, or nil.
NAME defaults to the operator at point.  Look in the current module,
then in the modules it extends or instantiates."
  (when (treesit-ready-p 'tlaplus t)
    (pcase (tlaplus-ts-mode--operator-scope name)
      (`(definition ,_ ,node)
       (xref-make-buffer-location (current-buffer) (treesit-node-start node)))
      (`(module ,name ,module)
       (tlaplus-ts-mode--imported-location
        name (tlaplus-ts-mode--module-imports module) nil)))))

(defun tlaplus-ts-mode--xref-backend ()
  "Provide navigation for module imports and defined operators."
  (cond ((tlaplus-ts-mode--module-at-point) 'tlaplus-ts-module)
        ((tlaplus-ts-mode--operator-location) 'tlaplus-ts-operator)))

(cl-defmethod xref-backend-identifier-at-point ((_backend (eql tlaplus-ts-operator)))
  (save-restriction
    (widen)
    (when-let* ((node (tlaplus-ts-mode--operator-reference-at-point)))
      (treesit-node-text node t))))

(cl-defmethod xref-backend-definitions ((_backend (eql tlaplus-ts-operator)) name)
  (when-let* ((location (tlaplus-ts-mode--operator-location name)))
    (list (xref-make name location))))

(cl-defmethod xref-backend-identifier-at-point ((_backend (eql tlaplus-ts-module)))
  (tlaplus-ts-mode--module-at-point))

(cl-defmethod xref-backend-definitions ((_backend (eql tlaplus-ts-module)) name)
  (let* ((local (tlaplus-ts-mode--local-module name))
         (source (unless local (tlaplus-ts-mode--module-source name)))
         (location
          (cond
           (local (xref-make-buffer-location (current-buffer) local))
           ((bufferp source) (xref-make-buffer-location source 1))
           (source (xref-make-file-location source 1 0)))))
    (when location (list (xref-make name location)))))

(defun tlaplus-ts-mode-newline ()
  "Insert a newline and keep indentation.
If point is between `{` and `}`, open a blank line and indent the closing brace."
  (interactive)
  (if (and (eq (char-before) ?{) (eq (char-after) ?}))
      (progn
        (newline)
        (when (functionp indent-line-function)
          (funcall indent-line-function))
        (save-excursion
          (newline)
          (when (functionp indent-line-function)
            (funcall indent-line-function))))
    (newline)
    (when (functionp indent-line-function)
      (funcall indent-line-function))))

;;;###autoload
(define-derived-mode tlaplus-ts-mode prog-mode "TLA+"
  "Major mode for editing TLA+ files."
  :syntax-table tlaplus-ts-mode-syntax-table
  :abbrev-table nil
  (setq-local fill-column (tlaplus-ts-mode--comment-fill-column
                           tlaplus-ts-mode-comment-box-width)
              comment-start "\\* "
              comment-end ""
              comment-start-skip (concat (regexp-quote "\\*") "[ \t]*")
              comment-use-syntax t
              syntax-propertize-function tlaplus-ts-mode--syntax-propertize)
  (when (boundp 'evil-nerd-commenter-comment-start)
    (setq-local evil-nerd-commenter-comment-start "\\* "))
  (setq-local indent-tabs-mode 'nil)
  (setq-local indent-line-function #'indent-relative-first-indent-point)
  (local-set-key (kbd "RET") #'tlaplus-ts-mode-newline)
  (setq-local tab-always-indent nil)
  (add-hook 'xref-backend-functions #'tlaplus-ts-mode--xref-backend nil t)
  (local-set-key (kbd "TAB") #'tab-to-tab-stop)
  ;; Configuration that is only possible if tree-sitter is present and ready
  ;; for TLA+ code.
  ;; FIXME: We only support tree-sitter-based parsing, so if you do NOT have
  ;; tree-sitter, we should really error and print a message.
  (when (treesit-ready-p 'tlaplus)
    (treesit-parser-create 'tlaplus)

    ;; Font-locking (Syntax Highlighting)
    (setq-local treesit-font-lock-feature-list
                tlaplus-ts-mode-treesit-font-lock-feature-list)
    (setq-local treesit-font-lock-settings (tlaplus-ts-mode--font-lock-settings))

    ;; Finally, set up Emacs' treesit manager & tree-sitter for use.
    (treesit-major-mode-setup)
    (setq-local imenu-create-index-function #'tlaplus-ts-mode--imenu-create-index
                imenu-auto-rescan t)))

;;; TLA+ Comment Box Functions

(defvar-local tlaplus-ts-mode--unboxed-comment-bounds nil
  "Markers around the editable comment, detached when no comment is tracked.")

(defun tlaplus-ts-mode--active-unboxed-comment-bounds ()
  (let ((bounds tlaplus-ts-mode--unboxed-comment-bounds))
    (and bounds (marker-buffer (car bounds)) bounds)))

(defun tlaplus-ts-mode--unboxed-comment-at-point ()
  (let ((bounds (tlaplus-ts-mode--active-unboxed-comment-bounds)))
    (and bounds (<= (point-min) (car bounds) (point) (cdr bounds) (point-max))
         bounds)))

(defun tlaplus-ts-mode--unboxed-comment-positions ()
  (when-let* ((bounds (tlaplus-ts-mode--active-unboxed-comment-bounds)))
    (cons (marker-position (car bounds)) (marker-position (cdr bounds)))))

(defun tlaplus-ts-mode--set-unboxed-comment-positions (positions)
  ;; Reuse the markers so earlier text deletions can still undo their
  ;; marker adjustments after a box or unbox is undone.
  (when (and positions (not tlaplus-ts-mode--unboxed-comment-bounds))
    (let ((end (make-marker)))
      (set-marker-insertion-type end t)
      (setq tlaplus-ts-mode--unboxed-comment-bounds (cons (make-marker) end))))
  (when-let* ((bounds tlaplus-ts-mode--unboxed-comment-bounds))
    (set-marker (car bounds) (car positions))
    (set-marker (cdr bounds) (cdr positions))))

(defun tlaplus-ts-mode--undo-unboxed-comment (positions restore)
  "Restore POSITIONS if RESTORE is non-nil, and record the inverse entry."
  (when restore
    (tlaplus-ts-mode--set-unboxed-comment-positions positions))
  (unless (eq buffer-undo-list t)
    (push (list 'apply #'tlaplus-ts-mode--undo-unboxed-comment positions (not restore))
          buffer-undo-list)))

(defmacro tlaplus-ts-mode--change-comment-box (track &rest body)
  "Run BODY atomically and record changes to comment bounds when TRACK is non-nil."
  (declare (indent 1) (debug (form body)))
  (let ((track-bounds (make-symbol "track-bounds")))
    `(let ((,track-bounds ,track))
       (atomic-change-group
         ;; Restore the before-image after undoing the text.  The other
         ;; entry queues the after-image to restore after redoing the text.
         (when ,track-bounds
           (tlaplus-ts-mode--undo-unboxed-comment
            (tlaplus-ts-mode--unboxed-comment-positions) nil))
         (prog1 (progn ,@body)
           (when ,track-bounds
             (push (list 'apply #'tlaplus-ts-mode--undo-unboxed-comment
                         (tlaplus-ts-mode--unboxed-comment-positions) nil)
                   buffer-undo-list)))))))

(defun tlaplus-ts-mode--box-region (start end width &optional rebox)
  "Box the text between START and END at WIDTH.
When REBOX is non-nil, END is before the comment's final newline."
  (let* ((border (concat "(*" (make-string (- width 4) ?*) "*)"))
         (room (- width tlaplus-ts-mode--comment-box-margin))
         (text (buffer-substring start end))
         (text (if (and (not rebox) (string-suffix-p "\n" text))
                   (substring text 0 -1)
                 text))
         (lines (split-string text "\n"))
         (line-number (line-number-at-pos start t)))
    ;; Refuse before changing the buffer, so that no line sticks out.
    (dolist (line lines)
      (when (> (string-width line) room)
        (user-error "Line %d is %d columns wide, but a box of width %d holds %d; \
rewrap it or give a wider box as a prefix argument"
                    line-number (string-width line) width room))
      (setq line-number (1+ line-number)))
    (delete-region start end)
    (goto-char start)
    (insert border "\n"
            (mapconcat (lambda (line)
                         (format "(* %s%s *)" line
                                 (make-string (- room (string-width line)) ?\s)))
                       lines "\n")
            "\n" border)
    (save-restriction
      (when rebox (widen))
      (cond
       ((not rebox) (insert "\n"))
       ((eq (char-after) ?\n) (forward-char 1))
       ((not (eobp)) (insert "\n"))))))

(defun tlaplus-ts-mode--paragraph-at-point ()
  "Return (START . END) of the paragraph at point for `tlaplus-comment-box'.
The paragraph is the run of non-blank lines around point.  END is at the
end of its last line.  Signal a `user-error' if point is on a blank line
or the paragraph is part of a comment box."
  (save-excursion
    (beginning-of-line)
    (when (looking-at-p "[ \t]*$")
      (user-error "Select text to box, or place point in a paragraph"))
    (let ((start (save-excursion
                   (if (re-search-backward "^[ \t]*$" nil t)
                       (line-beginning-position 2)
                     (point-min))))
          (end (save-excursion
                 (end-of-line)
                 (if (re-search-forward "^[ \t]*$" nil t)
                     (1- (match-beginning 0))
                   (point-max)))))
      (goto-char start)
      (when (re-search-forward "^[ \t]*(\\*.*\\*)[ \t]*$" end t)
        (user-error "Point is in a comment box; remove it with `tlaplus-remove-comment-box'"))
      (cons start end))))

(defun tlaplus-ts-mode--uncomment-lines (start end)
  "Drop line-comment markers between START and END if every line has one."
  (save-excursion
    (goto-char start)
    (let ((marker (rx line-start (* blank) "\\*" (? " "))))
      (when (cl-loop while (< (point) end)
                     always (looking-at-p marker)
                     do (forward-line 1))
        (goto-char start)
        (while (re-search-forward marker end t)
          (replace-match ""))))))

(defun tlaplus-comment-box (start end &optional width)
  "Wrap the region between START and END in a TLA+ comment box.
Interactively, with no active region, fill and rebox the unboxed
comment at point, or else fill and box the paragraph at point: the
lines around point up to blank lines.  If every line of the paragraph
is a line comment, drop the comment markers.
WIDTH defaults to `tlaplus-ts-mode-comment-box-width'.
A numeric prefix argument sets the width for this invocation.
A region is boxed as it stands, without filling, so that its layout
is kept.  If a line is too wide for the box, signal a `user-error' and
leave the buffer unchanged."
  (interactive
   (let ((width (and current-prefix-arg (prefix-numeric-value current-prefix-arg))))
     (if (or (use-region-p)
             (and (not transient-mark-mode)
                  (mark t)
                  (not (tlaplus-ts-mode--unboxed-comment-at-point))))
         (list (region-beginning) (region-end) width)
       (list nil nil width))))
  (setq width (or width tlaplus-ts-mode-comment-box-width))
  (unless (and (integerp width) (>= width 6))
    (user-error "TLA+ comment box width must be an integer of at least 6"))
  (let* ((bounds (tlaplus-ts-mode--active-unboxed-comment-bounds))
         (saved (tlaplus-ts-mode--unboxed-comment-positions))
         (rebox (and (null start) (null end)))
         (paragraph (and rebox
                         (not (tlaplus-ts-mode--unboxed-comment-at-point))
                         (tlaplus-ts-mode--paragraph-at-point))))
    ;; A refusal undoes the text changes but not the marker moves, so
    ;; restore the comment that was tracked before.
    (condition-case err
        (tlaplus-ts-mode--change-comment-box (or bounds paragraph)
          (if rebox
              (progn
                (when paragraph
                  ;; Track the paragraph inside the change group, so that undo
                  ;; restores the comment tracked before.
                  (tlaplus-ts-mode--set-unboxed-comment-positions paragraph)
                  (setq bounds tlaplus-ts-mode--unboxed-comment-bounds)
                  (tlaplus-ts-mode--uncomment-lines (car bounds) (cdr bounds)))
                (save-restriction
                  (narrow-to-region (car bounds) (cdr bounds))
                  (let ((fill-column (tlaplus-ts-mode--comment-fill-column width)))
                    (fill-region (point-min) (point-max))))
                (tlaplus-ts-mode--box-region (car bounds) (cdr bounds) width t)
                (tlaplus-ts-mode--set-unboxed-comment-positions nil))
            (let ((box-start (if (markerp start) (marker-position start) start))
                  (box-end (if (markerp end) (marker-position end) end))
                  (unboxed-start (and bounds (marker-position (car bounds))))
                  (unboxed-end (and bounds (marker-position (cdr bounds)))))
              (tlaplus-ts-mode--box-region box-start box-end width)
              (when bounds
                (cond
                 ;; Adjacent selections should leave the markers on the prose side.
                 ((= box-end unboxed-start) (set-marker (car bounds) (point)))
                 ((= box-start unboxed-end) (set-marker (cdr bounds) box-start))
                 ((and (< box-start unboxed-end) (> box-end unboxed-start))
                  (tlaplus-ts-mode--set-unboxed-comment-positions nil)))))))
      (error (tlaplus-ts-mode--set-unboxed-comment-positions saved)
             (signal (car err) (cdr err))))))

(defun tlaplus-remove-comment-box ()
  "Remove a TLA+ comment box around point.
Remember the editable text for `tlaplus-comment-box'."
  (interactive)
  (let ((border-pattern "^(\\*\\*+\\*)[ \t]*$")
        (comment-line-pattern "^(\\* \\(.*\\) \\*)[ \t]*$")
        top bottom)
    (save-excursion
      (setq top (re-search-backward border-pattern nil t)))
    (save-excursion
      (when (re-search-forward border-pattern nil t)
        (setq bottom (line-beginning-position))))
    (if (not (and top bottom))
        (message "No TLA+ comment box found.")
      (save-excursion
        (goto-char top)
        (forward-line 1)
        (let ((start (point)))
          (while (and (< (point) bottom) (looking-at comment-line-pattern))
            (forward-line 1))
          (if (and (< start bottom) (= (point) bottom))
              (let ((end (copy-marker (1- bottom) t))
                    (trailing-newline (< (line-end-position) (point-max))))
                (tlaplus-ts-mode--change-comment-box t
                  (delete-region bottom (line-beginning-position 2))
                  ;; Delete only the delimiters and padding so point keeps
                  ;; its position in the prose.
                  (while (> (point) start)
                    (forward-line -1)
                    (looking-at comment-line-pattern)
                    (let ((prefix-end (match-beginning 1)))
                      (goto-char (match-end 1))
                      (skip-chars-backward " \t" prefix-end)
                      (delete-region (point) (line-end-position))
                      (beginning-of-line)
                      (delete-region (point) prefix-end)))
                  (delete-region top start)
                  (unless trailing-newline
                    (delete-region end (1+ end)))
                  (tlaplus-ts-mode--set-unboxed-comment-positions
                   (cons top (marker-position end))))
                (message "TLA+ comment box removed."))
            (message "No valid TLA+ comment box found.")))))))

(defun tlaplus-remove-pluscal-translation ()
  "Remove PlusCal translation blocks from the buffer.
Match complete line-comment markers, including optional checksum annotations.
Validate every marker pair before deleting anything.  Signal a `user-error'
for missing, nested, or unmatched markers."
  (interactive)
  (save-excursion
    (goto-char (point-min))
    (let ((case-fold-search nil)
          (marker-pattern
           (rx line-start (* blank) "\\*" (+ blank)
               (group (or "BEGIN" "END")) (+ blank) "TRANSLATION"
               (optional (+ blank) "(" (* (not (any "\n\r"))) ")")
               (* blank) line-end))
          start regions)
      (while (re-search-forward marker-pattern nil t)
        (if (equal (match-string-no-properties 1) "BEGIN")
            (if start
                (user-error "Nested BEGIN TRANSLATION marker")
              (setq start (line-beginning-position)))
          (unless start
            (user-error "END TRANSLATION without BEGIN TRANSLATION"))
          (forward-line 1)
          (push (cons start (point)) regions)
          (setq start nil)))
      (when start
        (user-error "BEGIN TRANSLATION without END TRANSLATION"))
      ;; Regions are collected in reverse order, so offsets remain valid.
      (atomic-change-group
        (dolist (region regions)
          (delete-region (car region) (cdr region))))
      (message "Removed %d PlusCal translation block(s)." (length regions)))))

;; Add to auto-mode-alist to automatically use this mode for .tla files.
;;;###autoload
(add-to-list 'auto-mode-alist '("\\.tla\\'" . tlaplus-ts-mode))

;; Package autoloads handle PDF-first navigation before this mode loads.
;; Load the optional library here as well for users who require a local clone.
(require 'tlaplus-pdf nil t)

(provide 'tlaplus-ts-mode)
;;; tlaplus-ts-mode.el ends here
