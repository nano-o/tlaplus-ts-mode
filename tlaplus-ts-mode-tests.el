;;; tlaplus-ts-mode-tests.el --- Regression tests -*- lexical-binding: t; -*-
;; SPDX-License-Identifier: GPL-3.0-or-later

(require 'ert)
(require 'cl-lib)
(require 'tlaplus-ts-mode)

(defmacro tlaplus-ts-test-with-buffer (text &rest body)
  (declare (indent 1))
  `(with-temp-buffer
     ;; Unit tests also run on machines without the TLA+ grammar installed.
     (cl-letf (((symbol-function 'treesit-ready-p) (lambda (&rest _) nil)))
       (tlaplus-ts-mode))
     (insert ,text)
     (goto-char (point-min))
     ,@body))

(ert-deftest tlaplus-ts-uncomment-line ()
  (tlaplus-ts-test-with-buffer "\\* hello\n"
    (uncomment-region (point-min) (point-max))
    (should (equal (buffer-string) "hello\n"))))

(ert-deftest tlaplus-ts-comment-round-trip ()
  (tlaplus-ts-test-with-buffer "Foo == x * y\nBar == 2\n"
    (let ((original (buffer-string)))
      (comment-region (point-min) (point-max))
      (uncomment-region (point-min) (point-max))
      (should (equal original (buffer-string))))))

(ert-deftest tlaplus-ts-comment-box-width ()
  (let ((tlaplus-ts-mode-comment-box-width 77))
    (dolist (prefix '(nil 42))
      (tlaplus-ts-test-with-buffer "A comment\n"
        (push-mark (point-max) t t)
        (let ((current-prefix-arg prefix))
          (call-interactively #'tlaplus-comment-box))
        (should (equal (mapcar #'string-width (split-string (buffer-string) "\n" t))
                       (make-list 3 (or prefix 77))))))))

(ert-deftest tlaplus-ts-fill-fits-comment-box ()
  (dolist (width '(77 80))
    (let ((tlaplus-ts-mode-comment-box-width width)
          (text (mapconcat #'identity (make-list 16 "word") " ")))
      (tlaplus-ts-test-with-buffer text
        (should (= fill-column (- width 6)))
        (fill-region (point-min) (point-max))
        (tlaplus-comment-box (point-min) (point-max))
        (let ((lines (split-string (buffer-string) "\n" t)))
          (should (equal (mapcar #'string-width lines)
                         (make-list 4 width))))))))

(ert-deftest tlaplus-ts-rebox-fills-edited-comment ()
  (tlaplus-ts-test-with-buffer
      "Before == 1\nalpha beta\ngamma delta\n\none two\nthree four\nAfter == 2\n"
    (forward-line 1)
    (let ((start (point))
          (end (save-excursion (forward-line 5) (point))))
      (tlaplus-comment-box start end))
    (goto-char (point-min))
    (search-forward "alpha")
    (call-interactively #'tlaplus-remove-comment-box)
    (should (looking-at " beta"))
    (beginning-of-line)
    (insert "start ")
    (search-forward "four")
    (insert " five six seven")
    (let ((current-prefix-arg 22)
          (fill-column 40))
      (call-interactively #'tlaplus-comment-box)
      (should (= fill-column 40)))
    (let ((lines (split-string (buffer-string) "\n" t)))
      (should (equal (car lines) "Before == 1"))
      (should (equal (car (last lines)) "After == 2"))
      (should (equal (mapcar #'string-width (butlast (cdr lines)))
                     (make-list 8 22))))
    (goto-char (point-min))
    (search-forward "start")
    (call-interactively #'tlaplus-remove-comment-box)
    (should (equal (buffer-string)
                   (concat "Before == 1\nstart alpha beta\ngamma delta\n\n"
                           "one two three\nfour five six\nseven\nAfter == 2\n")))))

(ert-deftest tlaplus-ts-rebox-prefers-an-active-selection ()
  (let ((tlaplus-ts-mode-comment-box-width 18)
        (transient-mark-mode t))
    (tlaplus-ts-test-with-buffer "alpha\nbeta\n"
      (tlaplus-comment-box (point-min) (point-max))
      (goto-char (point-min))
      (search-forward "beta")
      (call-interactively #'tlaplus-remove-comment-box)
      (goto-char (point-min))
      (push-mark (save-excursion (forward-line 1) (line-end-position)) t t)
      (call-interactively #'tlaplus-comment-box)
      ;; Filling would have joined the lines.
      (should (string-match-p (regexp-quote "(* alpha        *)\n(* beta         *)")
                              (buffer-string)))
      (let ((boxed (buffer-string)))
        (deactivate-mark)
        (goto-char (point-min))
        (search-forward "beta")
        (should-error (call-interactively #'tlaplus-comment-box) :type 'user-error)
        (should (equal (buffer-string) boxed))))))

(ert-deftest tlaplus-ts-rebox-keeps-tracking-across-adjacent-selection ()
  (let ((tlaplus-ts-mode-comment-box-width 19)
        (transient-mark-mode t))
    (tlaplus-ts-test-with-buffer "Adjacent text\nalpha beta\ngamma delta\nAfter == 2\n"
      (forward-line 1)
      (tlaplus-comment-box (point) (line-beginning-position 3))
      (goto-char (point-min))
      (search-forward "beta")
      (call-interactively #'tlaplus-remove-comment-box)
      (goto-char (point-min))
      (push-mark (line-beginning-position 2) t t)
      (call-interactively #'tlaplus-comment-box)
      (deactivate-mark)
      (search-forward "beta")
      (call-interactively #'tlaplus-comment-box)
      (goto-char (point-min))
      (search-forward "gamma")
      (call-interactively #'tlaplus-remove-comment-box)
      (should (string-suffix-p "\nalpha beta\ngamma delta\nAfter == 2\n"
                               (buffer-string)))
      (should (string-match-p (regexp-quote "(* Adjacent text *)")
                              (buffer-string))))))

(ert-deftest tlaplus-ts-rebox-preserves-edge-blank-lines-at-eof ()
  (let ((tlaplus-ts-mode-comment-box-width 20))
    (dolist (trailing-newline '(nil t))
      (tlaplus-ts-test-with-buffer "\nalpha beta\n\n"
        (tlaplus-comment-box (point-min) (point-max))
        (unless trailing-newline (delete-char -1))
        (goto-char (point-min))
        (search-forward "alpha")
        (let ((boxed (buffer-string)))
          (call-interactively #'tlaplus-remove-comment-box)
          (should (equal (buffer-string)
                         (if trailing-newline "\nalpha beta\n\n" "\nalpha beta\n")))
          (call-interactively #'tlaplus-comment-box)
          (should (equal (buffer-string) boxed)))))))

(defun tlaplus-ts-test-unboxed-comment-text (word)
  (save-excursion
    (goto-char (point-min))
    (search-forward word)
    (when-let* ((bounds (tlaplus-ts-mode--unboxed-comment-at-point)))
      (buffer-substring-no-properties (car bounds) (cdr bounds)))))

(ert-deftest tlaplus-ts-comment-box-undo-redo ()
  (let ((transient-mark-mode t)
        (tlaplus-ts-mode-comment-box-width 18))
    (tlaplus-ts-test-with-buffer "alpha beta\ngamma delta\n"
      (tlaplus-comment-box (point-min) (point-max))
      (let ((first-box (buffer-string))
            (last-command nil))
        (buffer-enable-undo)
        (goto-char (point-min))
        (search-forward "beta")
        (call-interactively #'tlaplus-remove-comment-box)
        (dotimes (_ 2)
          (undo-boundary)
          (undo-only 1)
          (should (equal (buffer-string) first-box))
          (should-not (tlaplus-ts-test-unboxed-comment-text "beta"))
          (undo-redo 1)
          (should (equal (tlaplus-ts-test-unboxed-comment-text "beta")
                         "alpha beta\ngamma delta")))
        (undo-boundary)
        (goto-char (point-min))
        (search-forward "beta")
        (insert " revised")
        (undo-boundary)
        (call-interactively #'tlaplus-comment-box)
        (let ((filled-box (buffer-string)))
          (dotimes (_ 2)
            (undo-boundary)
            (undo-only 1)
            (should (equal (tlaplus-ts-test-unboxed-comment-text "beta")
                           "alpha beta revised\ngamma delta"))
            (undo-redo 1)
            (should (equal (buffer-string) filled-box))
            (should-not (tlaplus-ts-test-unboxed-comment-text "beta"))))))))

(ert-deftest tlaplus-ts-box-paragraph-at-point ()
  (let ((tlaplus-ts-mode-comment-box-width 20)
        (transient-mark-mode t))
    (tlaplus-ts-test-with-buffer
        "Before == 1\n\nalpha beta gamma delta\nepsilon\n\nAfter == 2\n"
      (let ((original (buffer-string))
            (last-command nil))
        (buffer-enable-undo)
        (search-forward "gamma")
        (call-interactively #'tlaplus-comment-box)
        (should (equal (buffer-string)
                       (concat "Before == 1\n\n"
                               "(******************)\n"
                               "(* alpha beta     *)\n"
                               "(* gamma delta    *)\n"
                               "(* epsilon        *)\n"
                               "(******************)\n"
                               "\nAfter == 2\n")))
        (should-not (tlaplus-ts-mode--active-unboxed-comment-bounds))
        ;; One undo restores the paragraph.
        (undo-boundary)
        (undo-only 1)
        (should (equal (buffer-string) original))))))

(ert-deftest tlaplus-ts-box-line-comment-paragraph ()
  (let ((tlaplus-ts-mode-comment-box-width 20))
    (tlaplus-ts-test-with-buffer "\\* alpha beta\n\\*\n\\* gamma\n\nOp == 1\n\n\\* kept\nx \\* y\n"
      (search-forward "beta")
      (call-interactively #'tlaplus-comment-box)
      (should (string-prefix-p (concat "(******************)\n"
                                       "(* alpha beta     *)\n"
                                       "(*                *)\n"
                                       "(* gamma          *)\n"
                                       "(******************)\n"
                                       "\nOp == 1\n")
                               (buffer-string)))
      ;; A paragraph with a line that is not a line comment keeps its markers.
      (search-forward "kept")
      (call-interactively #'tlaplus-comment-box)
      (should (string-suffix-p "(* \\* kept x \\* y *)\n(******************)\n"
                               (buffer-string))))))

;; Boxing a region does not fill it, so a line wider than the box is refused.
(ert-deftest tlaplus-ts-box-region-refuses-wide-line ()
  (let ((tlaplus-ts-mode-comment-box-width 14)
        (text "Before == 1\nalpha\nbeta gamma\nAfter == 2\n"))
    (tlaplus-ts-test-with-buffer text
      (forward-line 1)
      (let ((err (should-error
                  (tlaplus-comment-box (point) (line-beginning-position 3))
                  :type 'user-error)))
        (should (string-prefix-p "Line 3 is 10 columns wide, but a box of width 14 holds 8"
                                 (cadr err))))
      (should (equal (buffer-string) text))
      (tlaplus-comment-box (point) (line-beginning-position 3) 16)
      (should (equal (mapcar #'string-width
                             (butlast (cdr (split-string (buffer-string) "\n" t))))
                     (make-list 4 16))))))

;; A refused paragraph leaves the text and the tracked comment as they were.
(ert-deftest tlaplus-ts-box-paragraph-refuses-unbreakable-word ()
  (let ((tlaplus-ts-mode-comment-box-width 14)
        (text "\\* see https://example.org\n"))
    (tlaplus-ts-test-with-buffer text
      (should-error (call-interactively #'tlaplus-comment-box) :type 'user-error)
      (should (equal (buffer-string) text))
      (should-not (tlaplus-ts-mode--unboxed-comment-positions)))))

(ert-deftest tlaplus-ts-box-paragraph-refusals ()
  (tlaplus-ts-test-with-buffer "alpha\n\nbeta\n"
    (forward-line 1)
    (should-error (call-interactively #'tlaplus-comment-box) :type 'user-error)
    (should (equal (buffer-string) "alpha\n\nbeta\n"))))

(ert-deftest tlaplus-ts-undo-unbox-restores-previous-comment ()
  (tlaplus-ts-test-with-buffer "alpha\nBetween == 1\nbeta\n"
    (tlaplus-comment-box (point) (line-beginning-position 2))
    (forward-line 1)
    (tlaplus-comment-box (point) (point-max))
    (goto-char (point-min))
    (search-forward "alpha")
    (tlaplus-remove-comment-box)
    (should (eq buffer-undo-list t))
    (buffer-enable-undo)
    (search-forward "beta")
    (tlaplus-remove-comment-box)
    (should-not (tlaplus-ts-test-unboxed-comment-text "alpha"))
    (should (equal (tlaplus-ts-test-unboxed-comment-text "beta") "beta"))
    (let ((last-command nil))
      (undo-boundary)
      (undo-only 1)
      (should (equal (tlaplus-ts-test-unboxed-comment-text "alpha") "alpha"))
      (should-not (tlaplus-ts-test-unboxed-comment-text "beta"))
      (undo-redo 1)
      (should-not (tlaplus-ts-test-unboxed-comment-text "alpha"))
      (should (equal (tlaplus-ts-test-unboxed-comment-text "beta") "beta")))))

(ert-deftest tlaplus-ts-explicit-box-undo-restores-comment-tracking ()
  (dolist (adjacent '(nil t))
    (tlaplus-ts-test-with-buffer "Adjacent\nalpha beta\n"
      (forward-line 1)
      (tlaplus-comment-box (point) (point-max))
      (goto-char (point-min))
      (search-forward "beta")
      (tlaplus-remove-comment-box)
      (buffer-enable-undo)
      (goto-char (point-min))
      (unless adjacent (forward-line 1))
      (tlaplus-comment-box (point) (line-beginning-position 2))
      (let ((boxed (buffer-string))
            (last-command nil))
        (undo-boundary)
        (undo-only 1)
        (should (equal (buffer-string) "Adjacent\nalpha beta\n"))
        (should (equal (tlaplus-ts-test-unboxed-comment-text "beta") "alpha beta"))
        (undo-redo 1)
        (should (equal (buffer-string) boxed))
        (should (equal (tlaplus-ts-test-unboxed-comment-text "beta")
                       (and adjacent "alpha beta")))))))

(ert-deftest tlaplus-ts-undo-rebox-then-undo-deletion-and-edit ()
  (let ((transient-mark-mode t))
    (tlaplus-ts-test-with-buffer "Before\n\nalpha beta\nAfter\n"
      (forward-line 2)
      (tlaplus-comment-box (point) (line-beginning-position 2))
      (goto-char (point-min))
      (search-forward "alpha")
      (tlaplus-remove-comment-box)
      (buffer-enable-undo)
      ;; Delete across the opening marker, creating a native marker adjustment.
      (delete-region (- (point) 6) (point))
      (undo-boundary)
      (call-interactively #'tlaplus-comment-box)
      (undo-boundary)
      (let ((last-command nil)) (undo-only 1))
      (undo-boundary)
      (let ((last-command 'undo)) (undo-only 1))
      (should (equal (buffer-string) "Before\n\nalpha beta\nAfter\n"))
      (should (equal (tlaplus-ts-test-unboxed-comment-text "beta") "alpha beta"))
      (undo-boundary)
      (search-forward "beta")
      (insert " revised")
      (undo-boundary)
      (call-interactively #'tlaplus-comment-box)
      (should (string-match-p (regexp-quote "(* alpha beta revised") (buffer-string)))
      (should-not (tlaplus-ts-test-unboxed-comment-text "beta")))))

(ert-deftest tlaplus-ts-line-comment-syntax ()
  (tlaplus-ts-test-with-buffer "\\* unmatched ( and \" in comment\nFoo == 1\n"
    (search-forward "unmatched")
    (should (nth 4 (syntax-ppss)))
    (forward-line 1)
    (should-not (nth 4 (syntax-ppss)))
    (check-parens)))

(ert-deftest tlaplus-ts-nested-block-comment-syntax ()
  (tlaplus-ts-test-with-buffer "(* outer (* inner *) still outer\n\\* text\nend *)\nFoo == 1\n"
    (search-forward "still outer")
    (should (= 1 (nth 4 (syntax-ppss))))
    (search-forward "text")
    (should (= 1 (nth 4 (syntax-ppss))))
    (search-forward "Foo")
    (should-not (nth 4 (syntax-ppss)))
    (check-parens)))

(ert-deftest tlaplus-ts-strings-and-operators ()
  (tlaplus-ts-test-with-buffer "Foo == \"\\* (* \\\" text\"\nBar == x \\in S\n"
    (search-forward "text")
    (should (nth 3 (syntax-ppss)))
    (should-not (nth 4 (syntax-ppss)))
    (search-forward "Bar")
    (should-not (nth 3 (syntax-ppss)))
    (should-not (nth 4 (syntax-ppss)))
    (check-parens)))

(ert-deftest tlaplus-ts-comment-syntax-after-edit ()
  (tlaplus-ts-test-with-buffer "\\* unmatched (\nFoo == 1\n"
    (search-forward "unmatched")
    (should (nth 4 (syntax-ppss)))
    (goto-char (point-min))
    (delete-char 2)
    (search-forward "unmatched")
    (should-not (nth 4 (syntax-ppss)))
    (goto-char (point-min))
    (insert "\\*")
    (search-forward "unmatched")
    (should (nth 4 (syntax-ppss)))))

(ert-deftest tlaplus-ts-remove-real-translations ()
  (with-temp-buffer
    (insert "Before == 1\n\\* BEGIN TRANSLATION (chksum(pcal) = \"abc\" /\\ chksum(tla) = \"def\")\nGenerated == 2\n\\* END TRANSLATION\nBetween == 3\n  \\* BEGIN TRANSLATION\nGenerated == 4\n  \\* END TRANSLATION")
    (tlaplus-remove-pluscal-translation)
    (should (equal (buffer-string) "Before == 1\nBetween == 3\n"))))

(ert-deftest tlaplus-ts-preserve-marker-lookalikes ()
  (with-temp-buffer
    (insert "Note == \"BEGIN TRANSLATION\"\nImportant == 42\nOther == \"END TRANSLATION\"\n\\* BEGIN TRANSLATION example\n\\* END TRANSLATION example\n")
    (let ((original (buffer-string)))
      (tlaplus-remove-pluscal-translation)
      (should (equal (buffer-string) original)))))

(ert-deftest tlaplus-ts-reject-malformed-translations-atomically ()
  (dolist (malformed '("\\* BEGIN TRANSLATION\nunfinished\n"
                       "\\* END TRANSLATION\n"
                       "\\* BEGIN TRANSLATION\n\\* BEGIN TRANSLATION\n\\* END TRANSLATION\n"))
    (with-temp-buffer
      ;; Even a preceding valid block must survive validation failure.
      (insert "\\* BEGIN TRANSLATION\nGenerated == 1\n\\* END TRANSLATION\n" malformed)
      (let ((original (buffer-string)))
        (should-error (tlaplus-remove-pluscal-translation) :type 'user-error)
        (should (equal (buffer-string) original))))))

(ert-deftest tlaplus-ts-translation-removal-single-undo ()
  (with-temp-buffer
    (buffer-enable-undo)
    (insert "\\* BEGIN TRANSLATION\nGenerated == 1\n\\* END TRANSLATION\nKeep == 2\n\\* BEGIN TRANSLATION\nGenerated == 3\n\\* END TRANSLATION\n")
    (undo-boundary)
    (let ((original (buffer-string)))
      (tlaplus-remove-pluscal-translation)
      (should (equal (buffer-string) "Keep == 2\n"))
      (undo-boundary)
      (undo 1)
      (should (equal (buffer-string) original)))))


(defmacro tlaplus-ts-test-with-imenu (text &rest body)
  (declare (indent 1))
  `(progn
     (skip-unless (treesit-language-available-p 'tlaplus))
     (with-temp-buffer
       (tlaplus-ts-mode)
       (insert ,text)
       (goto-char (point-min))
       ,@body)))

(ert-deftest tlaplus-ts-imenu-groups-and-targets ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\nEXTENDS Naturals, Sequences\nCONSTANTS N, Op(_), Pair(_, _)\nVARIABLES x, y\nFoo(a) == a\nLOCAL Helper == 1\nf[x \\in Nat] == x\na ++ b == a\n====\n"
    (let ((index (funcall imenu-create-index-function)))
      (should (equal (mapcar (lambda (section)
                               (cons (car section) (mapcar #'car (cdr section))))
                             index)
                     '(("Operators" "Foo" "Helper" "f" "++")
                       ("Constants" "N" "Op" "Pair")
                       ("Variables" "x" "y")
                       ("Imports" "Naturals" "Sequences"))))
      (dolist (section index)
        (dolist (entry (cdr section))
          (goto-char (cdr entry))
          (should (looking-at (regexp-quote (car entry)))))))))

(ert-deftest tlaplus-ts-imenu-excludes-nested-names ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\n\\* Commented == 0\n(* BlockCommented == 0 *)\n(* --algorithm Example\nvariables hidden = 0;\nbegin Start: skip; end algorithm; *)\nFoo(a) == LET Hidden(b) == b IN Hidden(a)\n---- MODULE Inner ----\nCONSTANT InnerConstant\nInnerOp == 1\n====\n====\n"
    (should (equal (mapcar #'car (cdr (assoc "Operators"
                                           (funcall imenu-create-index-function))))
                   '("Foo")))
    (should-not (assoc "Constants" (funcall imenu-create-index-function)))))

(ert-deftest tlaplus-ts-imenu-empty-buffer ()
  (tlaplus-ts-test-with-imenu ""
    (should-not (funcall imenu-create-index-function))))

(ert-deftest tlaplus-ts-imenu-incomplete-edit ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\nGood == 1\nBroken ==\n====\n"
    (let ((index (funcall imenu-create-index-function)))
      (should (assoc "Good" (cdr (assoc "Operators" index))))
      (dolist (section index)
        (dolist (entry (cdr section))
          (should (stringp (car entry)))
          (should-not (equal "" (car entry)))
          (should (integer-or-marker-p (cdr entry))))))))

(ert-deftest tlaplus-ts-imenu-rescans-after-edit ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\nBefore == 1\n====\n"
    (should imenu-auto-rescan)
    (let ((entry (assoc "Before" (cdr (assoc "Operators" (imenu--make-index-alist t))))))
      (should entry)
      (goto-char (cdr entry))
      (delete-char (length "Before"))
      (insert "After"))
    (let ((operators (cdr (assoc "Operators" (imenu--make-index-alist t)))))
      (should-not (assoc "Before" operators))
      (should (assoc "After" operators)))))

(ert-deftest tlaplus-ts-imenu-preserves-point-and-narrowing ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\nFirst == 1\nSecond == 2\n====\n"
    (search-forward "Second")
    (beginning-of-line)
    (narrow-to-region (point) (line-end-position))
    (forward-char 2)
    (let ((position (point)) (start (point-min)) (end (point-max)))
      (should (equal (mapcar #'car (cdr (assoc "Operators"
                                             (funcall imenu-create-index-function))))
                     '("First" "Second")))
      (should (= position (point)))
      (should (= start (point-min)))
      (should (= end (point-max))))))


(defun tlaplus-ts-test-face (text)
  "Return the face at the first occurrence of TEXT in the current buffer."
  (save-excursion
    (goto-char (point-min))
    (search-forward text)
    (get-text-property (match-beginning 0) 'face)))

(ert-deftest tlaplus-ts-font-lock-keywords-and-declarations ()
  (let ((treesit-font-lock-level 3))
    (tlaplus-ts-test-with-imenu
        "---- MODULE Sample ----\nEXTENDS Naturals\nCONSTANTS Limit, Op(_)\nVARIABLE counter\nASSUME Limit > 0\nFoo(a) == IF a = TRUE THEN a ELSE FALSE\nf[i \\in Nat] == i\na ++ b == a\nTHEOREM Claim == TRUE\nPROOF OBVIOUS\n====\n"
      (font-lock-ensure)
      (dolist (text '("MODULE" "EXTENDS" "CONSTANTS" "VARIABLE" "ASSUME"
                      "IF" "THEN" "ELSE" "THEOREM" "PROOF" "OBVIOUS"))
        (should (eq (tlaplus-ts-test-face text) 'font-lock-keyword-face)))
      (dolist (text '("Sample" "Naturals"))
        (should (eq (tlaplus-ts-test-face text) 'font-lock-type-face)))
      (dolist (text '("Limit" "Op" "TRUE" "FALSE"))
        (should (eq (tlaplus-ts-test-face text) 'font-lock-constant-face)))
      (should (eq (tlaplus-ts-test-face "counter") 'font-lock-variable-name-face))
      (dolist (text '("Foo" "f[" "++" "Claim"))
        (should (eq (tlaplus-ts-test-face text) 'font-lock-function-name-face))))))

(ert-deftest tlaplus-ts-font-lock-literals ()
  (let ((treesit-font-lock-level 3))
    (tlaplus-ts-test-with-imenu
        "---- MODULE Sample ----\nValues == <<42, 3.14, \\b101, \\o17, \\hFF, \"IF TRUE 99\">>\n====\n"
      (font-lock-ensure)
      (dolist (text '("42" "3.14" "\\b101" "\\o17" "\\hFF"))
        (should (eq (tlaplus-ts-test-face text) 'font-lock-number-face)))
      (dolist (text '("\"IF" "IF" "TRUE" "99"))
        (should (eq (tlaplus-ts-test-face text) 'font-lock-string-face))))))

(ert-deftest tlaplus-ts-font-lock-preserves-comments-and-pluscal ()
  (let ((treesit-font-lock-level 3))
    (tlaplus-ts-test-with-imenu
        "---- MODULE Sample ----\n\\* IF TRUE 99\n(* THEOREM Hidden == 42 *)\n(* --algorithm Example\nvariables n = 7;\nbegin Start: print \"hello\"; (* inner comment *) end algorithm; *)\n====\n"
      (font-lock-ensure)
      (dolist (text '("IF" "TRUE" "99" "THEOREM" "Hidden" "42" "inner comment"))
        (should (eq (tlaplus-ts-test-face text) 'font-lock-comment-face)))
      (dolist (text '("--algorithm" "variables" "7" "hello"))
        (should (eq (tlaplus-ts-test-face text) 'default))))))

(ert-deftest tlaplus-ts-font-lock-levels ()
  (dolist (treesit-font-lock-level '(1 2 3 4))
    (tlaplus-ts-test-with-imenu
        "---- MODULE Sample ----\nFoo == IF TRUE THEN \"text\" ELSE 42\n====\n"
      (font-lock-ensure)
      (should (eq (tlaplus-ts-test-face "Foo") 'font-lock-function-name-face))
      (should (eq (eq (tlaplus-ts-test-face "IF") 'font-lock-keyword-face)
                  (>= treesit-font-lock-level 2)))
      (should (eq (eq (tlaplus-ts-test-face "text") 'font-lock-string-face)
                  (>= treesit-font-lock-level 2)))
      (should (eq (eq (tlaplus-ts-test-face "42") 'font-lock-number-face)
                  (>= treesit-font-lock-level 3))))))

(ert-deftest tlaplus-ts-font-lock-updates-after-edit ()
  (let ((treesit-font-lock-level 3))
    (tlaplus-ts-test-with-imenu
        "---- MODULE Sample ----\nFoo == TRUE\n====\n"
      (font-lock-ensure)
      (should (eq (tlaplus-ts-test-face "TRUE") 'font-lock-constant-face))
      (search-forward "TRUE")
      (replace-match "\"TRUE\"" t t)
      (font-lock-ensure)
      (should (eq (tlaplus-ts-test-face "TRUE") 'font-lock-string-face)))))


(ert-deftest tlaplus-ts-xref-import-context ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\nEXTENDS Naturals, Sequences\nA == INSTANCE Other WITH N <- 1\nLOCAL INSTANCE Hidden\nFoo == LET B == INSTANCE Inner IN B!Bar\n\\* INSTANCE Commented\n====\n"
    (dolist (name '("Naturals" "Sequences" "Other" "Hidden" "Inner"))
      (goto-char (point-min))
      (search-forward name)
      (backward-char 1)
      (should (equal name (tlaplus-ts-mode--module-at-point)))
      (should (eq (tlaplus-ts-mode--xref-backend) 'tlaplus-ts-module)))
    (dolist (name '("Sample" "A ==" "N <-" "B!Bar" "Commented"))
      (goto-char (point-min))
      (search-forward name)
      (backward-char 1)
      (should-not (tlaplus-ts-mode--module-at-point)))))

(ert-deftest tlaplus-ts-xref-operator-targets ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\nSafeStmt(v) == v\nLOCAL Helper == 1\nf[x \\in {1}] == x\nUse == SafeStmt(f[Helper])\n====\n"
    (dolist (entry '(("SafeStmt(" "SafeStmt" "SafeStmt(v)")
                     ("Helper]" "Helper" "Helper ==")
                     ("f[" "f" "f[x")))
      (goto-char (point-min))
      (search-forward "Use == ")
      (search-forward (car entry))
      (backward-char)
      (let* ((backend (xref-find-backend))
             (name (xref-backend-identifier-at-point backend))
             (item (car (xref-backend-definitions backend name)))
             (marker (xref-location-marker (xref-item-location item))))
        (should (eq backend 'tlaplus-ts-operator))
        (should (equal name (nth 1 entry)))
        (should (eq (marker-buffer marker) (current-buffer)))
        (goto-char marker)
        (should (looking-at (regexp-quote (nth 2 entry))))))))

(ert-deftest tlaplus-ts-xref-operator-let-and-recursion ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\nOuter == 1\nUse == LET RECURSIVE Local(_)\n           Local(x) == IF x = Outer THEN x ELSE Local(Outer)\n       IN Local(Outer)\n====\n"
    (dolist (occurrence '("ELSE Local" "IN Local"))
      (goto-char (point-min))
      (search-forward occurrence)
      (let ((node (tlaplus-ts-mode--operator-definition "Local")))
        (should node)
        (goto-char (treesit-node-start node))
        (should (looking-at "Local(x) =="))))))

(ert-deftest tlaplus-ts-xref-operator-ignores-shadowed-and-qualified-names ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\nMatch == 1\nApply(Match(_)) == Match(1)\nQuantified == \\A <<Match, Other>> \\in Set : Match\nImported == Ref!Match(Match)\nRecord == [Match |-> Match].Match\n\\* Match\n====\n"
    (dolist (occurrence '("== Match(" ": Match" "!Match(" "].Match" "\\* Match"))
      (goto-char (point-min))
      (search-forward occurrence)
      (when (eq (char-before) ?\() (backward-char))
      (backward-char)
      (should-not (tlaplus-ts-mode--xref-backend)))
    (search-backward "Match(Match)")
    (search-forward "(Match")
    (should (eq (tlaplus-ts-mode--xref-backend) 'tlaplus-ts-operator))))

(ert-deftest tlaplus-ts-xref-nested-module ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\n---- MODULE Nested ----\nValue == 1\n====\nA == INSTANCE Nested\n====\n"
    (search-forward "INSTANCE Nested")
    (let* ((xref (car (xref-backend-definitions 'tlaplus-ts-module "Nested")))
           (marker (xref-location-marker (xref-item-location xref))))
      (should (eq (marker-buffer marker) (current-buffer)))
      (goto-char marker)
      (should (looking-at "Nested ----")))))

(ert-deftest tlaplus-ts-xref-search-precedence ()
  (let* ((root (make-temp-file "tlaplus-xref-" t))
         (child (expand-file-name "nested/" root))
         (library (expand-file-name "library/" root))
         (tlaplus-ts-mode-module-search-path (list library))
         (process-environment (copy-sequence process-environment)))
    (unwind-protect
        (progn
          (make-directory (expand-file-name ".git" root))
          (make-directory child)
          (make-directory library)
          (setenv "TLA_LIBRARY" nil)
          (setenv "TLA2TOOLS_JAR" nil)
          (dolist (directory (list root child library))
            (with-temp-file (expand-file-name "Target.tla" directory)
              (insert "---- MODULE Target ----\n====\n")))
          (tlaplus-ts-test-with-imenu
              "---- MODULE Sample ----\nEXTENDS Target\n====\n"
            (setq default-directory child)
            (dolist (directory (list child root library))
              (let* ((item (car (xref-backend-definitions 'tlaplus-ts-module "Target")))
                     (location (xref-item-location item)))
                (should (equal (xref-file-location-file location)
                               (expand-file-name "Target.tla" directory))))
              (delete-file (expand-file-name "Target.tla" directory)))))
      (delete-directory root t))))

(ert-deftest tlaplus-ts-xref-environment-and-missing-module ()
  (let ((library (make-temp-file "tlaplus-library-" t))
        (process-environment (copy-sequence process-environment))
        (tlaplus-ts-mode-module-search-path nil))
    (unwind-protect
        (progn
          (setenv "TLA_LIBRARY" library)
          (setenv "TLA2TOOLS_JAR" nil)
          (with-temp-file (expand-file-name "LibraryOnly.tla" library)
            (insert "---- MODULE LibraryOnly ----\n====\n"))
          (tlaplus-ts-test-with-imenu
              "---- MODULE Sample ----\nEXTENDS LibraryOnly\n====\n"
            (setq default-directory temporary-file-directory)
            (should (xref-backend-definitions 'tlaplus-ts-module "LibraryOnly"))
            (should-not (xref-backend-definitions 'tlaplus-ts-module "NonexistentModule987"))
            (should-not (xref-backend-definitions 'tlaplus-ts-module "../LibraryOnly"))))
      (delete-directory library t))))

(ert-deftest tlaplus-ts-xref-standard-module-from-jar ()
  (skip-unless (and (executable-find "zip") (executable-find "unzip")))
  (let* ((root (make-temp-file "tlaplus-jar-" t))
         (jar (expand-file-name "tla2tools.jar" root))
         (member "tla2sany/StandardModules/TestStandard.tla")
         opened)
    (unwind-protect
        (progn
          (make-directory (file-name-directory (expand-file-name member root)) t)
          (with-temp-file (expand-file-name member root)
            (insert "---- MODULE TestStandard ----\nValue == 1\n====\n"))
          (let ((default-directory root))
            (should (= 0 (call-process "zip" nil nil nil "-q" jar member))))
          (tlaplus-ts-test-with-imenu
              "---- MODULE Sample ----\nEXTENDS TestStandard\n====\n"
            (setq default-directory root)
            (let* ((item (car (xref-backend-definitions 'tlaplus-ts-module "TestStandard")))
                   (marker (xref-location-marker (xref-item-location item))))
              (setq opened (marker-buffer marker))
              (with-current-buffer opened
                (should buffer-read-only)
                (should (eq major-mode 'tlaplus-ts-mode))
                (should-not (buffer-modified-p))
                (should (looking-at "---- MODULE TestStandard ----")))
              (should (eq opened (tlaplus-ts-mode--jar-module jar "TestStandard"))))))
      (when (buffer-live-p opened) (kill-buffer opened))
      (delete-directory root t))))

(defun tlaplus-ts-test-location-at (occurrence)
  "Return the operator xref location for the name ending OCCURRENCE."
  (goto-char (point-min))
  (search-forward occurrence)
  (backward-char)
  (when (eq (tlaplus-ts-mode--xref-backend) 'tlaplus-ts-operator)
    (let ((item (car (xref-backend-definitions
                      'tlaplus-ts-operator
                      (xref-backend-identifier-at-point 'tlaplus-ts-operator)))))
      (and item (xref-item-location item)))))

(defmacro tlaplus-ts-test-with-modules (modules &rest body)
  "Write MODULES, an alist of names and texts, to a temporary Git root.
Run BODY with `root' bound to its directory."
  (declare (indent 1))
  `(let ((root (file-name-as-directory (make-temp-file "tlaplus-imports-" t)))
         (tlaplus-ts-mode-module-search-path nil)
         (process-environment (copy-sequence process-environment)))
     (unwind-protect
         (progn
           (setenv "TLA_LIBRARY" nil)
           (setenv "TLA2TOOLS_JAR" nil)
           (make-directory (expand-file-name ".git" root))
           (pcase-dolist (`(,name . ,text) ,modules)
             (with-temp-file (expand-file-name (concat name ".tla") root)
               (insert text)))
           ,@body)
       (delete-directory root t))))

(ert-deftest tlaplus-ts-xref-operator-in-imported-modules ()
  (skip-unless (treesit-language-available-p 'tlaplus))
  (tlaplus-ts-test-with-modules
      '(("Base" . "---- MODULE Base ----\nEXTENDS Deep\nCONSTANTS Nodes, Weight(_)\nOp(x) == x\nLOCAL Hidden == 1\nLOCAL INSTANCE Private\nINSTANCE Shared\nTHEOREM Claim == TRUE\n====\n")
        ("Deep" . "---- MODULE Deep ----\nEXTENDS Base\nDeepOp == 2\n====\n")
        ("Private" . "---- MODULE Private ----\nSecret == 3\n====\n")
        ("Shared" . "---- MODULE Shared ----\nVARIABLE state\nPublic == 4\n====\n")
        ("Mine" . "---- MODULE Mine ----\nMineOp == 5\n====\n"))
    (tlaplus-ts-test-with-imenu
        (concat "---- MODULE Sample ----\nEXTENDS Base\nLOCAL INSTANCE Mine\n"
                "Use == Op(Nodes) + Weight(DeepOp) + Public + state + MineOp\n"
                "Hide == Hidden + Secret + Missing\n"
                "Bound(Op) == Op\n"
                "THEOREM Mine2 == Use BY Claim\n====\n")
      (setq default-directory root)
      (pcase-dolist (`(,occurrence ,module ,line ,column)
                     '(("Use == Op" "Base" 4 0)
                       ("(Nodes" "Base" 3 10)
                       ("+ Weight" "Base" 3 17)
                       ("(DeepOp" "Deep" 3 0)
                       ("+ Public" "Shared" 3 0)
                       ("+ state" "Shared" 2 9)
                       ("+ MineOp" "Mine" 2 0)
                       ("BY Claim" "Base" 8 8)))
        (let ((location (tlaplus-ts-test-location-at occurrence)))
          (should location)
          (should (equal (xref-file-location-file location)
                         (expand-file-name (concat module ".tla") root)))
          (should (equal (list (xref-file-location-line location)
                               (xref-file-location-column location))
                         (list line column)))))
      ;; LOCAL definitions and LOCAL INSTANCE do not reach importers, the
      ;; import cycle between Base and Deep ends, and a parameter shadows
      ;; an imported operator.
      (dolist (occurrence '("Hidden" "Secret" "Missing" "Bound(Op) == Op"))
        (should-not (tlaplus-ts-test-location-at occurrence))))))

(ert-deftest tlaplus-ts-xref-operator-in-visited-module ()
  (skip-unless (treesit-language-available-p 'tlaplus))
  (tlaplus-ts-test-with-modules
      '(("Base" . "---- MODULE Base ----\nOp == 1\n====\n"))
    (let ((visited (find-file-noselect (expand-file-name "Base.tla" root))))
      (unwind-protect
          (progn
            ;; Unsaved edits in a buffer visiting the module count.
            (with-current-buffer visited
              (goto-char (point-min))
              (search-forward "Op == 1\n")
              (insert "Added == 2\n"))
            (tlaplus-ts-test-with-imenu
                "---- MODULE Sample ----\nEXTENDS Base\nUse == Op + Added\n====\n"
              (setq default-directory root)
              (let ((marker (xref-location-marker (tlaplus-ts-test-location-at "+ Added"))))
                (should (eq (marker-buffer marker) visited))
                (with-current-buffer visited
                  (goto-char marker)
                  (should (looking-at "Added == 2"))))))
        (with-current-buffer visited (set-buffer-modified-p nil))
        (kill-buffer visited)))))

(ert-deftest tlaplus-ts-xref-local-theorems-and-declarations ()
  (tlaplus-ts-test-with-imenu
      "---- MODULE Sample ----\nCONSTANT Limit\nVARIABLE count\nM == INSTANCE Other\nLEMMA Step == count <= Limit\nTHEOREM Main == TRUE BY Step DEF M\n====\n"
    (dolist (entry '(("<= Limit" "Limit\n") ("Step == count" "count\n")
                     ("BY Step" "Step ==") ("DEF M" "M ==")))
      (let ((marker (xref-location-marker (tlaplus-ts-test-location-at (car entry)))))
        (should (eq (marker-buffer marker) (current-buffer)))
        (goto-char marker)
        (should (looking-at (regexp-quote (nth 1 entry))))))))

(provide 'tlaplus-ts-mode-tests)
;;; tlaplus-ts-mode-tests.el ends here
