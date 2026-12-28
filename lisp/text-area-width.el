;;; text-area-width.el --- minor mode for a narrow text area  -*- lexical-binding: t -*-

;; Copyright (C) 2026 Free Software Foundation, Inc.

;; Maintainer: emacs-devel@gnu.org
;; Keywords: convenience

;; This file is part of GNU Emacs.

;; GNU Emacs is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; GNU Emacs is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with GNU Emacs.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; In `text-area-width-mode', long lines wrap at the column that
;; `text-area-width' specifies instead of the window edge.  Use it
;; together with `visual-line-mode' to wrap between words.

;;; Code:

;;;###autoload
(define-minor-mode text-area-width-mode
  "Toggle a limit for the width of the text area.
While the mode is enabled, windows that display the buffer use at most
`text-area-width' columns for its text, by default the value of
`fill-column'.

If `text-area-center' is non-nil, the text is in the middle of the
window.  `text-area-border' says whether there is a line along the right
edge of the text, or along both edges.

This mode does not change where in a line the display engine breaks it,
see `visual-line-mode' for that."
  :lighter nil
  ;; The variable is defined in C.
  :variable text-area-width-mode
  (when (and text-area-width-mode
             (not display-fill-column-indicator-character))
    (setq display-fill-column-indicator-character
          (if (char-displayable-p ?\u2502) ?\u2502 ?|))))

(provide 'text-area-width)

;;; text-area-width.el ends here
