;;; cursor-sensor-tests.el --- Tests for cursor-sensor.el  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Free Software Foundation, Inc.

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

;;; Code:

(require 'ert)
(require 'cursor-sensor)

(ert-deftest cursor-sensor-tests-intangible-in-new-window ()
  "Point leaves intangible text in a window that was never displayed."
  (save-window-excursion
    (with-temp-buffer
      (insert "abc" (propertize "defgh" 'cursor-intangible t) "ijk\n")
      (set-window-buffer nil (current-buffer))
      (dolist (test '((5 . 4) (8 . 10) (2 . 2)))
        (set-window-parameter nil 'cursor-intangible--last-point nil)
        (set-window-point nil (car test))
        (cursor-sensor-move-to-tangible (selected-window))
        (should (= (window-point) (cdr test)))))))

;;; cursor-sensor-tests.el ends here
