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

;; Provides a minor mode interface for the variable `text-area-width',
;; with which long lines wrap at a column instead of the window edge.
;; Use it together with `visual-line-mode' to wrap between words.

;;; Code:

;;;###autoload
(define-minor-mode text-area-width-mode
  "Toggle a limit for the width of the text area.
While the mode is enabled, windows that display the buffer use at most
`text-area-width' columns for its text.  If that variable has no value in
the buffer, the mode uses its default value, or t, which stands for the
value of `fill-column', if the default is nil.

If `text-area-center' is non-nil, the text is in the middle of the
window.  `text-area-border' says whether there is a line along the right
edge of the text, or along both edges.

This mode does not change where in a line the display engine breaks it,
see `visual-line-mode' for that."
  :lighter nil
  (if text-area-width-mode
      (progn
        (unless display-fill-column-indicator-character
          (setq display-fill-column-indicator-character
                (if (char-displayable-p ?\u2502) ?\u2502 ?|)))
        (unless text-area-width
          (kill-local-variable 'text-area-width)
          (unless text-area-width
            (setq text-area-width t))))
    (setq text-area-width nil)))

(provide 'text-area-width)

;;; text-area-width.el ends here
