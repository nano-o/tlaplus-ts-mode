;;; tlaplus-pdf.el --- Navigate between TLA+ and TLATeX PDFs -*- lexical-binding: t; -*-
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run `tlaplus-pdf-view' at a line in a .tla module to jump to its typeset
;; position in PDF Tools.  Ctrl-click, double-click, and Ctrl-right-click
;; in a generated PDF navigate back to the module.  The commands offer
;; to save the module and regenerate missing or older build outputs.

;;; Code:

(require 'cl-lib)

(declare-function image-mode-window-get "image-mode" (prop &optional winprops))
(declare-function pdf-cache-renderpage-highlight "pdf-cache" (page width &rest regions))
(declare-function pdf-info-synctex-backward-search "pdf-info" (page &optional x y file-or-buffer))
(declare-function pdf-info-synctex-forward-search "pdf-info" (source &optional line column file-or-buffer))
(declare-function pdf-util-scale "pdf-util" (list-of-edges-or-pos scale &optional rounding-fn))
(declare-function pdf-util-scroll-to-edges "pdf-util" (edges &optional eager-p))
(declare-function pdf-view-apply-hotspot-functions "pdf-view" (window page image-size))
(declare-function pdf-view-display-image "pdf-view" (image page &optional window inhibit-slice-p))
(declare-function pdf-view-goto-page "pdf-view" (page &optional window))
(declare-function pdf-view-image-size "pdf-view" (&optional displayed-p window page))
(declare-function pdf-view-image-type "pdf-view" ())
(declare-function pdf-view-mode "pdf-view" ())
(defvar pdf-view--current-rotation)

(defgroup tlaplus-pdf nil
  "Navigate between TLA+ modules and typeset PDFs."
  :group 'tlaplus-ts-mode)

(defcustom tlaplus-pdf-build-command nil
  "Function selecting a PDF build command for a TLA+ module.
The function receives the absolute SOURCE and PDF file names, with
`default-directory' set to SOURCE's directory.  Return the program and its
arguments as a list of strings, or nil to use the bundled builder.
For a project with a Make target for the PDF, return for example
  (list \"make\" \"-B\" \"--\" (file-relative-name pdf)).
Commands must produce the PDF and its .tex, .synctex.gz and .tla-map files."
  :type '(choice (const :tag "Bundled TLATeX builder" nil) function))

(defcustom tlaplus-pdf-build-inputs nil
  "Function returning additional input files for SOURCE's PDF build.
Call with the absolute SOURCE file name from SOURCE's directory.
Return a list of file names, relative to that directory or absolute.
Return nil for modules with no extra inputs."
  :type '(choice (const :tag "Track the source module only" nil) function))

(defcustom tlaplus-pdf-build-wrapper nil
  "Command prefix prepended to the TLA+ PDF builder's program and arguments.
Use a list of strings, for example
  \='(\"systemd-run\" \"--user\" \"--scope\" \"--collect\"
    \"-p\" \"MemoryMax=6G\" \"-p\" \"MemorySwapMax=0\")."
  :type '(repeat string))

(defconst tlaplus-pdf--library-file (or load-file-name buffer-file-name)
  "File from which this library was loaded.")

(defun tlaplus-pdf--bundled-command (source)
  (let* ((name "tools/tlaplus-pdf-build")
         (library (or tlaplus-pdf--library-file (locate-library "tlaplus-pdf")))
         (installed (expand-file-name name (file-name-directory library)))
         (helper (if (file-executable-p installed)
                     installed
                   (expand-file-name name (file-name-directory (file-truename library))))))
    (unless (and (file-regular-p helper) (file-executable-p helper))
      (user-error "Cannot execute %s. Install tlaplus-ts-mode with its tools directory" helper))
    (list helper source)))

(defun tlaplus-pdf--local-file-p (file extension)
  (and file
       (not (file-remote-p file))
       (equal (file-name-extension file) extension)))

(defun tlaplus-pdf--additional-inputs (source)
  (when tlaplus-pdf-build-inputs
    (let ((default-directory (file-name-directory source)))
      (mapcar #'expand-file-name (funcall tlaplus-pdf-build-inputs source)))))

(defun tlaplus-pdf--source-for-pdf (pdf)
  (when (tlaplus-pdf--local-file-p pdf "pdf")
    (let* ((pdf-directory (directory-file-name (file-name-directory pdf)))
           (directory (file-name-directory pdf-directory))
           (source (expand-file-name (concat (file-name-base pdf) ".tla") directory)))
      (when (and (equal (file-name-nondirectory pdf-directory) "pdf")
                 (file-regular-p source))
        source))))

(defun tlaplus-pdf--outputs-current-p (source pdf)
  (let ((base (file-name-sans-extension pdf))
        (inputs (cons source (tlaplus-pdf--additional-inputs source))))
    (cl-every (lambda (extension)
                (let ((output (concat base extension)))
                  (and (file-regular-p output) (file-readable-p output)
                       (not (cl-some (lambda (input) (file-newer-than-file-p input output))
                                     inputs)))))
              '(".pdf" ".tex" ".synctex.gz" ".tla-map"))))

(defun tlaplus-pdf--rebuild (source pdf)
  (let* ((default-directory (file-name-directory source))
         (command (or (and tlaplus-pdf-build-command
                           (funcall tlaplus-pdf-build-command source pdf))
                      (tlaplus-pdf--bundled-command source)))
         (argv (append tlaplus-pdf-build-wrapper command))
         (target (file-name-nondirectory pdf))
         (log (get-buffer-create "*TLA+ PDF build*")))
    (with-current-buffer log
      (let ((inhibit-read-only t))
        (erase-buffer)))
    (message "Building %s…" target)
    (unless (equal 0 (apply #'call-process (car argv) nil (list log t) nil (cdr argv)))
      (display-buffer log)
      (user-error "Could not build %s. See *TLA+ PDF build*" target))))

(defun tlaplus-pdf--ensure-outputs (source pdf)
  "Offer to rebuild missing or older outputs.  Return non-nil if rebuilt."
  (let* ((buffer (find-buffer-visiting source))
         (modified (and buffer (buffer-modified-p buffer))))
    (when (or modified (not (tlaplus-pdf--outputs-current-p source pdf)))
      (unless (or modified (file-readable-p source))
        (user-error "Save the TLA+ module before building its PDF"))
      (unless (y-or-n-p (format "%s%s and its source map? "
                               (if modified "Save the TLA+ module and rebuild " "Build ")
                               (file-name-nondirectory pdf)))
        (user-error "The PDF and its source map need rebuilding"))
      (when modified
        (with-current-buffer buffer (save-buffer)))
      (tlaplus-pdf--rebuild source pdf)
      (unless (tlaplus-pdf--outputs-current-p source pdf)
        (user-error "The build did not produce current PDF artifacts for %s"
                    (file-name-nondirectory source)))
      t)))

(defun tlaplus-pdf--refresh (buffer &optional force)
  "Reload BUFFER if its file changed, or if FORCE is non-nil."
  (when buffer
    (with-current-buffer buffer
      (when (or force (not (verify-visited-file-modtime buffer)))
        (when (buffer-modified-p)
          (user-error "Save or discard edits in %s before refreshing it" (buffer-name)))
        (revert-buffer t t t)))))

(defun tlaplus-pdf--mapped-line (pdf line &optional inverse)
  "Map LINE from the module to TeX, or from TeX if INVERSE is non-nil."
  (with-temp-buffer
    (insert-file-contents-literally (concat (file-name-sans-extension pdf) ".tla-map"))
    (goto-char (point-min))
    (catch 'mapped
      (while (re-search-forward
              "^\\([0-9]+\\)\t\\([0-9]+\\)\t\\([0-9]+\\)\t\\([0-9]+\\)$" nil t)
        (let ((tla-start (string-to-number (match-string 1)))
              (tla-end (string-to-number (match-string 2)))
              (tex-start (string-to-number (match-string 3)))
              (tex-end (string-to-number (match-string 4))))
          (if inverse
              (when (<= tex-start line tex-end) (throw 'mapped tla-start))
            (when (<= tla-start line tla-end) (throw 'mapped tex-start))))))))

(defun tlaplus-pdf--highlight (window page edges)
  (with-selected-window window
    (pdf-view-goto-page page window)
    (let* ((size (pdf-view-image-size nil window page))
           (width (car size))
           (edges (mapcar (lambda (edge) (max 0.0 (min 1.0 edge))) edges))
           (image (pdf-cache-renderpage-highlight page width
                                                  (list "gold" "dark orange" 0.35 edges))))
      (pdf-view-display-image
       (create-image image (pdf-view-image-type) t
                     :width width :rotation (or pdf-view--current-rotation 0)
                     :map (pdf-view-apply-hotspot-functions window page size)
                     :pointer 'arrow)
       page window)
      (pdf-util-scroll-to-edges (pdf-util-scale edges size #'round)))))

;;;###autoload
(defun tlaplus-pdf-view ()
  "Show and highlight the typeset position of this TLA+ source line."
  (interactive)
  (let ((source buffer-file-name))
    (unless (tlaplus-pdf--local-file-p source "tla")
      (user-error "This buffer must visit a local .tla file"))
    (unless (require 'pdf-view nil t)
      (user-error "Install PDF Tools (pdf-tools) and run M-x pdf-tools-install"))
    (unless (verify-visited-file-modtime (current-buffer))
      (user-error "The TLA+ source changed on disk. Refresh it before jumping"))
    (let* ((base (expand-file-name (concat "pdf/" (file-name-base source))
                                   (file-name-directory source)))
           (pdf (concat base ".pdf"))
           (rebuilt (tlaplus-pdf--ensure-outputs source pdf))
           (line (line-number-at-pos nil t))
           (tex-line (tlaplus-pdf--mapped-line pdf line))
           (visited (find-buffer-visiting pdf)))
      (tlaplus-pdf--refresh visited rebuilt)
      (unless tex-line (user-error "No typeset content for TLA+ line %d" line))
      (let ((buffer (or visited (find-file-noselect pdf))))
        (with-current-buffer buffer
          (unless (derived-mode-p 'pdf-view-mode)
            (pdf-view-mode))
          (tlaplus-pdf--enable-inverse))
        (let* ((location (pdf-info-synctex-forward-search (concat base ".tex") tex-line 0 buffer))
               (window (display-buffer buffer '((display-buffer-reuse-window display-buffer-pop-up-window)))))
          (unless (window-live-p window) (user-error "Could not display %s" pdf))
          (tlaplus-pdf--highlight window (alist-get 'page location) (alist-get 'edges location)))))))

(defun tlaplus-pdf-backward (event)
  "Jump to the TLA+ source for the PDF position at mouse EVENT."
  (interactive "@e")
  (let* ((pdf buffer-file-name)
         (source (tlaplus-pdf--source-for-pdf pdf))
         (posn (event-start event)))
    (unless source (user-error "This PDF has no corresponding TLA+ module"))
    (unless (posn-image posn) (user-error "Click on the PDF page"))
    (let ((rebuilt (tlaplus-pdf--ensure-outputs source pdf)))
      (when (or rebuilt (not (verify-visited-file-modtime (current-buffer))))
        (tlaplus-pdf--refresh (current-buffer) rebuilt)
        (user-error "The PDF was updated. Click the typeset position again")))
    (let* ((window (posn-window posn))
           (page (if (bound-and-true-p pdf-view-roll-minor-mode)
                     (/ (+ (posn-point posn) 3) 4)
                   ;; The PDF Tools macro reads this image-mode property.
                   ;; Reading it directly keeps PDF Tools optional at compile time.
                   (image-mode-window-get 'page window)))
           (size (pdf-view-image-size nil window page))
           (xy (posn-object-x-y posn))
           (location (pdf-info-synctex-backward-search page
                                                       (/ (car xy) (float (car size)))
                                                       (/ (cdr xy) (float (cdr size)))))
           (tex (concat (file-name-sans-extension pdf) ".tex"))
           (input (alist-get 'filename location))
           (line (and input
                      (file-equal-p (expand-file-name input (file-name-directory pdf)) tex)
                      (tlaplus-pdf--mapped-line pdf (alist-get 'line location) t))))
      (unless line (user-error "No TLA+ source at this PDF position"))
      (let ((buffer (find-buffer-visiting source)))
        (tlaplus-pdf--refresh buffer)
        (pop-to-buffer (or buffer (find-file-noselect source)))
        (widen)
        (push-mark)
        (goto-char (point-min))
        (forward-line (1- line))))))

(defvar tlaplus-pdf-inverse-mode-map (make-sparse-keymap))

;; Update the existing map on reload.  The remap also applies when PDF Tools'
;; own minor mode wins the initial lookup for Ctrl-click or double-click.
(define-key tlaplus-pdf-inverse-mode-map [remap pdf-sync-backward-search-mouse]
            #'tlaplus-pdf-backward)
(dolist (key '([C-mouse-1] [double-mouse-1] [C-mouse-3]))
  (define-key tlaplus-pdf-inverse-mode-map key #'tlaplus-pdf-backward))
(define-key tlaplus-pdf-inverse-mode-map [C-down-mouse-3] #'ignore)

(define-minor-mode tlaplus-pdf-inverse-mode
  "Enable source navigation for a PDF generated from a TLA+ module."
  :lighter nil
  :keymap tlaplus-pdf-inverse-mode-map)

(defun tlaplus-pdf--enable-inverse ()
  (when (derived-mode-p 'pdf-view-mode)
    (when-let* ((source (tlaplus-pdf--source-for-pdf buffer-file-name)))
      (when (or (file-regular-p (concat (file-name-sans-extension buffer-file-name) ".tla-map"))
                (tlaplus-pdf--additional-inputs source))
        (tlaplus-pdf-inverse-mode 1)))))

;;;###autoload
(defun tlaplus-pdf-setup ()
  "Enable inverse navigation for new and already-open generated PDFs."
  (add-hook 'pdf-view-mode-hook #'tlaplus-pdf--enable-inverse)
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer (tlaplus-pdf--enable-inverse))))

(tlaplus-pdf-setup)

;;;###autoload (with-eval-after-load 'pdf-view (tlaplus-pdf-setup))

(provide 'tlaplus-pdf)
;;; tlaplus-pdf.el ends here
