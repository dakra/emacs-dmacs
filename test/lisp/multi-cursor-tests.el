;;; multi-cursor-tests.el --- Tests for multi-cursor.el  -*- lexical-binding: t; -*-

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
(require 'cl-lib)
(require 'multi-cursor)
(require 'elec-pair)
(require 'kmacro)
(require 'rect)

(defvar-keymap multi-cursor-tests-map
  :parent global-map
  "<f5>" #'multi-cursor-tests-command
  "<f6>" #'undo-only
  "<f7>" #'undo-redo
  "<f8>" #'multi-cursor-tests-forward-3)

(defun multi-cursor-tests-forward-3 ()
  "Move point by three characters."
  (interactive "^")
  (forward-char 3))

(defun multi-cursor-tests--state ()
  "Return the text of the buffer, with | at point and ! at other cursors."
  (let ((text (buffer-string)))
    (dolist (place (sort (cons (cons (point) "|")
                               (mapcar (lambda (position) (cons position "!"))
                                       (multi-cursor-positions)))
                         (lambda (a b) (> (car a) (car b)))))
      (setq text (concat (substring text 0 (1- (car place)))
                         (cdr place)
                         (substring text (1- (car place))))))
    (substring-no-properties text)))

(defun multi-cursor-tests--keys (keys)
  "Run the commands that are bound to KEYS."
  (execute-kbd-macro (kbd keys)))

(defmacro multi-cursor-tests--with (text &rest body)
  "Evaluate BODY in a buffer with TEXT.
In TEXT, | is point, and ! marks the other cursors."
  (declare (indent 1))
  `(save-window-excursion
     (with-temp-buffer
       (let ((kill-ring nil) (kill-ring-yank-pointer nil)
             (interprogram-cut-function nil)
             (interprogram-paste-function nil)
             (multi-cursor--repeated (make-hash-table))
             (transient-mark-mode t)
             (current-prefix-arg nil)
             (inhibit-message t))
         (switch-to-buffer (current-buffer) t t)
         (use-local-map multi-cursor-tests-map)
         (insert ,text)
         (let (others main)
           (goto-char (point-min))
           (while (re-search-forward "[|!]" nil t)
             (let ((char (char-before)))
               (delete-char -1)
               (if (eq char ?|) (setq main (point-marker))
                 (push (point-marker) others))))
           (goto-char main)
           (buffer-enable-undo)
           (mapc #'multi-cursor-add others)
           (multi-cursor-update))
         ,@body))))

(defmacro multi-cursor-tests--check (text keys expected)
  "Check that KEYS turn TEXT into EXPECTED."
  `(multi-cursor-tests--with ,text
     (multi-cursor-tests--keys ,keys)
     (should (equal (multi-cursor-tests--state) ,expected))))

(ert-deftest multi-cursor-tests-edit ()
  (multi-cursor-tests--check "a|b\nc!d\ne!f" "x y" "axy|b\ncxy!d\nexy!f")
  (multi-cursor-tests--check "!ab\nc|d\nef!" "x" "x!ab\ncx|d\nefx!")
  (multi-cursor-tests--check "ab|c\nde!f" "DEL" "a|c\nd!f")
  (multi-cursor-tests--check "|a b\n!c d" "M-f" "a| b\nc! d")
  (multi-cursor-tests--check "a|b\nc!d" "RET" "a\n|b\nc\n!d")
  (multi-cursor-tests--check "|a b\n!c d" "C-u 3 z" "zzz|a b\nzzz!c d"))

(ert-deftest multi-cursor-tests-merge ()
  (multi-cursor-tests--check "a!b|c!d\ne!f" "C-a x" "x|abcd\nx!ef")
  (multi-cursor-tests--with "a!b|c!d"
    (multi-cursor-tests--keys "C-a")
    (should-not multi-cursor-mode)
    (should-not (cl-remove-if-not
                 (lambda (overlay) (overlay-get overlay 'secondary-cursor))
                 (overlays-in (point-min) (point-max))))))

(ert-deftest multi-cursor-tests-merge-empty-region ()
  "A cursor with an empty region is merged with one that has a region."
  (dolist (text '("!ab|" "|ab!"))
    (multi-cursor-tests--with text
      (multi-cursor-tests--keys "C-SPC M-f")
      (should-not multi-cursor-mode)
      (should (equal (list (point) (mark) mark-active) '(3 1 t))))))

(ert-deftest multi-cursor-tests-merge-after-once ()
  "Cursors are merged when a command moves only the main one."
  (multi-cursor-tests--check "!ab\ncd|" "M-< x" "x|ab\ncd")
  (multi-cursor-tests--check "!a\nb|" "C-r a RET x" "x|a\nb"))

(ert-deftest multi-cursor-tests-deactivate-regions ()
  "The regions are deactivated together."
  (multi-cursor-tests--with "|aa bb\n!cc dd\nee"
    (delete-selection-mode 1)
    (unwind-protect
        (progn
          (defalias 'multi-cursor-tests-command
            (lambda () (interactive "e") (deactivate-mark)))
          (multi-cursor-tests--keys "C-SPC M-f")
          (command-execute (lambda () (interactive) (deactivate-mark)))
          (multi-cursor-tests--keys "x")
          (should (equal (multi-cursor-tests--state) "aax| bb\nccx! dd\nee")))
      (delete-selection-mode -1))))

(ert-deftest multi-cursor-tests-deactivate-regions-between-commands ()
  "A mouse click deactivates the main region before its command runs."
  (multi-cursor-tests--with "|aa bb\n!cc dd\nee"
    (multi-cursor-tests--keys "C-SPC M-f")
    (deactivate-mark)
    (command-execute #'beginning-of-buffer)
    (should-not (multi-cursor--active (car multi-cursor--cursors))))
  ;; Regions that differ stay as they are.
  (multi-cursor-tests--with "|aa bb\n!cc dd\nee"
    (multi-cursor-tests--keys "C-SPC M-f")
    (setq mark-active nil)
    (multi-cursor-update)
    (command-execute #'beginning-of-buffer)
    (should (multi-cursor--active (car multi-cursor--cursors)))))

(ert-deftest multi-cursor-tests-quit-regions ()
  "\\`C-g' first deactivates the regions, also if point has none."
  (multi-cursor-tests--with "|foo bar foo"
    (multi-cursor-tests--keys "C-SPC M-f C->")
    (multi-cursor-add 6)
    (multi-cursor-update)
    (multi-cursor-tests--keys "C-v")
    (should-not mark-active)
    (multi-cursor-tests--keys "C-g")
    (should (equal (multi-cursor-tests--state) "foo! b|ar foo!"))
    (should-not (cl-some #'multi-cursor--active multi-cursor--cursors))
    (should-not (cl-some (lambda (overlay) (overlay-get overlay 'face))
                         (overlays-in (point-min) (point-max))))
    (multi-cursor-tests--keys "C-g")
    (should-not multi-cursor-mode)))

(ert-deftest multi-cursor-tests-prefix-quit ()
  "\\`C-g' first cancels a prefix argument."
  (multi-cursor-tests--with "|a\n!b"
    (should (eq (condition-case nil (multi-cursor-tests--keys "C-u C-g")
                  (quit 'quit))
                'quit))
    (should (equal (multi-cursor-tests--state) "|a\n!b"))
    (multi-cursor-tests--keys "C-g")
    (should (equal (multi-cursor-tests--state) "|a\nb"))))

(ert-deftest multi-cursor-tests-prefix-quit-regions ()
  "With a prefix argument, \\`C-g' deactivates all regions."
  (multi-cursor-tests--with "|ab ab"
    (multi-cursor-tests--keys "C-SPC M-f C->")
    (condition-case nil (multi-cursor-tests--keys "C-u C-g") (quit nil))
    (should-not mark-active)
    (should-not (cl-some #'multi-cursor--active multi-cursor--cursors))
    (should (equal (multi-cursor-tests--state) "ab| ab!"))))

(ert-deftest multi-cursor-tests-quit-without-transient-mark ()
  (multi-cursor-tests--with "|ab\n!cd"
    (setq transient-mark-mode nil)
    (multi-cursor-tests--keys "C-SPC C-f C-g C-g")
    (should-not multi-cursor-mode)))

(ert-deftest multi-cursor-tests-other-window ()
  "All cursors stay when another window of the buffer is selected."
  (multi-cursor-tests--with "ab ab |ab ab ab"
    (multi-cursor-tests--keys "C-SPC M-f C-> C-> C-< C-<")
    (let ((window (selected-window)))
      (multi-cursor-tests--keys "C-x 2 C-v C-x o")
      (should-not (eq (selected-window) window))
      (should (equal (multi-cursor-tests--state) "ab! ab! ab| ab! ab!"))
      (multi-cursor-tests--keys "x")
      (should (equal (multi-cursor-tests--state)
                     "abx! abx! abx| abx! abx!"))
      (multi-cursor-tests--keys "C-x o")
      (should (eq (selected-window) window))
      (should (equal (multi-cursor-tests--state)
                     "abx! abx! abx! abx| abx!"))
      (multi-cursor-tests--keys "C-v C-x 0 y")
      (should (= (length (multi-cursor-positions)) 4))
      (should (equal (buffer-string) "abxy abxy abxy abxy abxy")))))

(ert-deftest multi-cursor-tests-other-window-point ()
  "A command can move point in another window of the buffer."
  (multi-cursor-tests--with "|ab\n!ab\nab"
    (let ((window (split-window)))
      ;; Motion leaves a window alone that was at the main cursor.
      (multi-cursor-tests--keys "C-f")
      (should (= (window-point window) 1))
      (multi-cursor-tests--keys "C-b x")
      (should (= (window-point window) 2))
      (defalias 'multi-cursor-tests-command
        (lambda () (interactive) (set-window-point window 9) (insert "y")))
      (multi-cursor-tests--keys "<f5>")
      (should (= (window-point window) 10))
      (set-window-point window (point))
      (defalias 'multi-cursor-tests-command
        (lambda () (interactive) (select-window window) (goto-char 9)))
      (multi-cursor-tests--keys "<f5>")
      (should (eq (selected-window) window))
      (should (= (point) 9)))))

(ert-deftest multi-cursor-tests-search-other-window ()
  "Isearch moves only the main cursor, which stays there."
  (multi-cursor-tests--with "|ab cd\n!ab cd\nab"
    (multi-cursor-tests--keys "C-x 2 C-v C-x o C-s c d C-x o")
    (should (equal (multi-cursor-tests--state) "ab cd!\n|ab cd\nab"))
    (multi-cursor-tests--keys "C-x o")
    (should (equal (multi-cursor-tests--state) "ab cd|\n!ab cd\nab"))))

(ert-deftest multi-cursor-tests-window-of-other-buffer ()
  "No cursor stays behind when the windows were left through another buffer."
  (multi-cursor-tests--with "|ab !cd\nxxyy"
    (let ((first (selected-window))
          (window (split-window)))
      (set-window-point window 9)
      (with-temp-buffer
        (select-window (split-window))
        (switch-to-buffer (current-buffer) t t)
        (multi-cursor-tests--keys "C-f"))
      (select-window window)
      (multi-cursor-tests--keys "C-e")
      (should (equal (multi-cursor-tests--state) "ab cd!\nxxyy|"))
      (should-not (eq (selected-window) first)))))

(ert-deftest multi-cursor-tests-clone-in-window ()
  "Killing a clone of the buffer leaves the cursors of the original alone."
  (multi-cursor-tests--with "|ab\n!ab"
    (let ((buffer (current-buffer))
          (clone (clone-indirect-buffer " *clone*" nil)))
      (select-window (split-window))
      (switch-to-buffer clone t t)
      (multi-cursor-tests--keys "C-f")
      (switch-to-buffer buffer t t)
      (kill-buffer clone)
      (goto-char 1)
      (multi-cursor-tests--keys "x")
      (should (equal (buffer-string) "xab\nxab")))))

(ert-deftest multi-cursor-tests-new-variable ()
  "Variables can be added while there are cursors."
  (defvar multi-cursor-tests-variable 0)
  (let ((multi-cursor-variables multi-cursor-variables))
    (multi-cursor-tests--with "|a\n!b"
      (defalias 'multi-cursor-tests-command
        (lambda ()
          (interactive)
          (insert (number-to-string
                   (setq multi-cursor-tests-variable
                         (+ multi-cursor-tests-variable (char-after)))))))
      (multi-cursor-tests--keys "M-d")
      (undo-boundary)
      (setq multi-cursor-variables
            (cons 'multi-cursor-tests-variable multi-cursor-variables))
      (multi-cursor-tests--keys "C-y C-a C-SPC C-a <f5> SPC <f5>")
      (should (equal (multi-cursor-tests--state) "97 194|a\n98 196!b")))))

(ert-deftest multi-cursor-tests-errors ()
  "An error at one cursor stops neither it nor the others."
  (multi-cursor-tests--check "|ab\nc!d\ne!f" "C-f C-f x" "abx|\ncd\nx!efx!")
  (multi-cursor-tests--with "ab\nc!d\nef|"
    (ignore-errors (multi-cursor-tests--keys "C-f"))
    (should (equal (multi-cursor-tests--state) "ab\ncd!\nef|")))
  (multi-cursor-tests--with "a|b\ncd!"
    (multi-cursor-tests--keys "C-f")
    (should (equal (multi-cursor-tests--state) "ab|\ncd!"))
    (multi-cursor-tests--keys "x")
    (should (equal (multi-cursor-tests--state) "abx|\ncdx!"))))

(ert-deftest multi-cursor-tests-regions ()
  (multi-cursor-tests--with "|foo foo foo"
    (delete-selection-mode 1)
    (unwind-protect
        (progn
          (multi-cursor-tests--keys "C-SPC M-f C-> C->")
          (should (equal (multi-cursor-tests--state) "foo| foo! foo!"))
          (multi-cursor-tests--keys "x")
          (should (equal (multi-cursor-tests--state) "x| x! x!"))
          (multi-cursor-tests--keys "<f6>")
          (should (equal (buffer-string) "foo foo foo")))
      (delete-selection-mode -1))))

(ert-deftest multi-cursor-tests-adjacent-regions ()
  "Text that replaces a region does not get into the next region."
  (dolist (keys '("C-SPC <f8> C-> C->" "M-> C-SPC C-3 C-b C-< C-<"
                  "<f8> C-SPC <f8> C-> C-<"
                  "<f8> <f8> C-SPC C-3 C-b C-> C-<"))
    (multi-cursor-tests--with "|foofoofoo"
      (delete-selection-mode 1)
      (unwind-protect
          (progn
            (multi-cursor-tests--keys keys)
            (should (= (length (multi-cursor-positions)) 2))
            (multi-cursor-tests--keys "x y")
            (should (equal (buffer-string) "xyxyxy"))
            (multi-cursor-tests--keys "DEL DEL")
            (should (equal (buffer-string) "")))
        (delete-selection-mode -1)))))

(ert-deftest multi-cursor-tests-delete-region-with-cursor ()
  "Cursors in the main region meet when that is replaced."
  (delete-selection-mode 1)
  (unwind-protect
      (progn
        (multi-cursor-tests--with "|foo a\nfoo! b\n"
          (multi-cursor-tests--keys "C-SPC M-> x")
          (should (equal (buffer-string) "x")))
        (multi-cursor-tests--with "|foo a\nfoo! b\nend"
          (multi-cursor-tests--keys "C-SPC C-s b RET C-d")
          (should (equal (buffer-string) "\nend"))))
    (delete-selection-mode -1)))

(ert-deftest multi-cursor-tests-delete-selection-supersede ()
  (multi-cursor-tests--with "|foo foo"
    (delete-selection-mode 1)
    (unwind-protect
        (progn
          (multi-cursor-tests--keys "C-SPC M-f C-> C-d")
          (should (equal (multi-cursor-tests--state) "| !")))
      (delete-selection-mode -1))))

(ert-deftest multi-cursor-tests-kill-ring ()
  (multi-cursor-tests--check "|ab\n!cd\n!ef" "C-k C-y C-y"
                             "abab|\ncdcd!\nefef!")
  (multi-cursor-tests--check "|a b\n!c d" "M-d M-d C-e C-y" "a b|\nc d!")
  (multi-cursor-tests--check "|a b\n!c d" "M-d C-f M-d C-y M-y" " a|\n c!")
  ;; Text of another program is the same for all cursors.
  (multi-cursor-tests--with "|a\n!b"
    (let* ((texts (list "other"))
           (interprogram-paste-function (lambda () (pop texts))))
      (multi-cursor-tests--keys "C-y"))
    (should (equal (buffer-string) "othera\notherb"))))

(ert-deftest multi-cursor-tests-kill-elsewhere ()
  "All cursors yank what was killed in another buffer."
  (multi-cursor-tests--with "|ab\n!cd"
    (multi-cursor-tests--keys "M-d")
    (with-temp-buffer
      (insert "new")
      (setq last-command nil)
      (kill-region (point-min) (point-max)))
    (multi-cursor-tests--keys "C-y")
    (should (equal (multi-cursor-tests--state) "new|\nnew!"))))

(ert-deftest multi-cursor-tests-kill-append ()
  "A cursor does not append to the kill of another one."
  (multi-cursor-tests--check "|ab cd\nX\n!ab cd\nY"
                             "M-d C-f C-S-<backspace> C-y"
                             " cd\n|X\n cd\n!Y")
  (multi-cursor-tests--with "|ab\ncd\nef"
    (multi-cursor-tests--keys "C-k C-n C-> C-M-w C-k C-y")
    (should (equal (multi-cursor-tests--state) "\nabcd|\nabef!")))
  ;; There is nothing to kill at the main cursor.
  (multi-cursor-tests--with "!ab\ncd\n|"
    (dolist (key '("C-k" "C-k" "C-y"))
      (setq last-command this-command
            this-command (keymap-lookup nil key))
      (should-error (command-execute this-command)))
    (should (equal (multi-cursor-tests--state) "ab\n!cd\n|"))))

(ert-deftest multi-cursor-tests-kill-merge ()
  "Cursors that meet by killing join their kills."
  (dolist (main '("|one\n!two\n!three\nrest" "!one\n|two\n!three\nrest"
                  "!one\n!two\n|three\nrest"))
    (multi-cursor-tests--check main "C-k C-k C-y" "one\ntwo\nthree\n|rest")
    (multi-cursor-tests--check main "C-S-<backspace> C-y"
                               "one\ntwo\nthree\n|rest"))
  (multi-cursor-tests--check "|ab!cd e" "C-SPC C-f C-f C-w C-y" "abcd| e")
  (multi-cursor-tests--check "ab|cd! e" "M-DEL M-DEL C-y" "abcd| e")
  ;; Cursors that meet by moving do not.
  (multi-cursor-tests--check "|ab !cd\n" "M-d C-a C-y" "ab| \n"))

(ert-deftest multi-cursor-tests-kill-without-mark ()
  "A new cursor has no mark."
  (multi-cursor-tests--with "foo b|ar\nfoo bar\n"
    (should-error (multi-cursor-tests--keys "C-> C-e C-w"))
    (should (equal (buffer-string) "foo bar\nfoo bar\n"))))

(ert-deftest multi-cursor-tests-killed-rectangle ()
  (multi-cursor-tests--with "!ab\n|cd\n!ef"
    (let (killed-rectangle)
      (multi-cursor-tests--keys "C-k C-g")
      (should-not multi-cursor-mode)
      (should (equal killed-rectangle '("ab" "cd" "ef"))))))

(ert-deftest multi-cursor-tests-undo ()
  (multi-cursor-tests--with "a|b\nc!d\ne!f"
    (multi-cursor-tests--keys "x y C-f DEL")
    (should (equal (multi-cursor-tests--state) "axy|\ncxy!\nexy!"))
    (multi-cursor-tests--keys "<f6>")
    (should (equal (multi-cursor-tests--state) "axyb|\ncxyd!\nexyf!"))
    (multi-cursor-tests--keys "<f6>")
    (should (equal (multi-cursor-tests--state) "a|b\nc!d\ne!f"))
    (multi-cursor-tests--keys "<f7>")
    (should (equal (multi-cursor-tests--state) "axy|b\ncxy!d\nexy!f"))
    (multi-cursor-tests--keys "<f7>")
    (should (equal (multi-cursor-tests--state) "axy|\ncxy!\nexy!"))
    (multi-cursor-tests--keys "<f6> <f6> z")
    (should (equal (multi-cursor-tests--state) "az|b\ncz!d\nez!f"))))

(ert-deftest multi-cursor-tests-undo-merge ()
  "Undo brings back cursors that have been merged."
  (multi-cursor-tests--with "a!b|c\nd!"
    (multi-cursor-tests--keys "x M-DEL")
    (should (equal (multi-cursor-tests--state) "|c\n!"))
    (multi-cursor-tests--keys "<f6>")
    (should (equal (multi-cursor-tests--state) "ax!bx|c\ndx!"))
    (multi-cursor-tests--keys "<f7>")
    (should (equal (multi-cursor-tests--state) "|c\n!"))))

(ert-deftest multi-cursor-tests-undo-merge-all ()
  "Undo brings back the cursors when only the main one was left."
  (multi-cursor-tests--with "|foo a !foo b"
    (multi-cursor-tests--keys "x C-k")
    (should-not multi-cursor-mode)
    (multi-cursor-tests--keys "<f6>")
    (should (equal (multi-cursor-tests--state) "x|foo a x!foo b"))
    (multi-cursor-tests--keys "<f7>")
    (should (equal (multi-cursor-tests--state) "x|"))
    (should-not multi-cursor-mode)
    (multi-cursor-tests--keys "<f6> <f6>")
    (should (equal (multi-cursor-tests--state) "|foo a !foo b"))
    (multi-cursor-tests--keys "z")
    (should (equal (multi-cursor-tests--state) "z|foo a z!foo b")))
  ;; A motion command has merged them, and a plain change follows.
  (multi-cursor-tests--with "a|b!c"
    (multi-cursor-tests--keys "x C-a y <f6>")
    (should (equal (multi-cursor-tests--state) "|axbxc"))
    (multi-cursor-tests--keys "<f6>")
    (should (equal (multi-cursor-tests--state) "a|b!c")))
  ;; Deletions that are undone together.
  (multi-cursor-tests--with "xy|zw!"
    (multi-cursor-tests--keys "DEL DEL")
    (should-not multi-cursor-mode)
    (multi-cursor-tests--keys "<f6>")
    (should (equal (buffer-string) "xyzw"))
    (should multi-cursor-mode)))

(ert-deftest multi-cursor-tests-undo-restores-cursor ()
  "A cursor that undo restores shares no state with the main one."
  (multi-cursor-tests--with "|ab\nab!"
    (multi-cursor-tests--keys "x")
    (multi-cursor-unmark-next)
    (multi-cursor-add (point-max))
    (multi-cursor-update)
    (multi-cursor-tests--keys "<f6> C-SPC C-e C-SPC")
    (should (equal (multi-cursor-tests--state) "ab|\nab!"))
    (should (cl-every (lambda (marker) (<= marker 3)) mark-ring))))

(ert-deftest multi-cursor-tests-undo-boundary ()
  "Undo takes back only the last command."
  (let ((mode delete-selection-mode))
    (unwind-protect
        (progn
          (delete-selection-mode 1)
          (multi-cursor-tests--check "|ab cd ef\nzz!" "M-u M-F C-d <f6>"
                                     "AB cd| ef\nzz!"))
      (delete-selection-mode (if mode 1 -1)))))

(ert-deftest multi-cursor-tests-undo-with-regions ()
  "Undo is not restricted to the main region."
  (multi-cursor-tests--with "|ab\n!cd"
    (multi-cursor-tests--keys "C-SPC C-e")
    (command-execute #'multi-cursor-reverse-regions)
    (should (equal (buffer-string) "cd\nab"))
    (multi-cursor-tests--keys "C-/")
    (should (equal (buffer-string) "ab\ncd"))))

(ert-deftest multi-cursor-tests-undo-wrapper ()
  "A command that calls `undo' runs once."
  (defalias 'multi-cursor-tests-command
    (lambda () (interactive) (undo-only)))
  (multi-cursor-tests--check "|a\n!b" "x C-f y <f5> <f5>" "|a\n!b"))

(ert-deftest multi-cursor-tests-undo-after-quit ()
  (multi-cursor-tests--with "a|b\nc!d"
    (multi-cursor-tests--keys "x C-g <f6>")
    (should (equal (multi-cursor-tests--state) "a|b\ncd"))
    (multi-cursor-tests--keys "<f7>")
    (should (equal (multi-cursor-tests--state) "ax|b\ncxd"))
    ;; Other cursors that have merged since then do not change that.
    (multi-cursor-add 1)
    (multi-cursor-update)
    (multi-cursor-tests--keys "C-a")
    (should-not multi-cursor-mode)
    (multi-cursor-tests--keys "<f6>")
    (should (equal (multi-cursor-tests--state) "a|b\ncd"))
    ;; Neither do cursors that undo has just brought back.
    (multi-cursor-tests--keys "<f7>")
    (multi-cursor-add 1)
    (multi-cursor-update)
    (multi-cursor-tests--keys "y C-a <f6>")
    (should (equal (multi-cursor-tests--state) "!ax|b\ncxd"))
    (multi-cursor-tests--keys "<f6>")
    (should (equal (multi-cursor-tests--state) "!a|b\ncd"))))

(ert-deftest multi-cursor-tests-undo-limit ()
  "Long runs of typed characters are undone in the same steps everywhere."
  (multi-cursor-tests--with "|\n!"
    (multi-cursor-tests--keys (mapconcat #'identity (make-list 50 "a") " "))
    (let ((lengths nil))
      (while (> (buffer-size) 1)
        (multi-cursor-tests--keys "<f6>")
        (goto-char (point-min))
        (push (- (pos-eol) (pos-bol)) lengths)
        (should (= (buffer-size) (1+ (* 2 (car lengths)))))
        (should (< (length lengths) 10)))
      (should (= (length lengths) 3)))))

(ert-deftest multi-cursor-tests-change-group ()
  "A change group can start between characters that are undone together."
  (multi-cursor-tests--with "a|\nb!"
    (multi-cursor-tests--keys "x")
    (let ((group (prepare-change-group))
          (last-command #'self-insert-command))
      (activate-change-group group)
      (defalias 'multi-cursor-tests-command
        (lambda () (interactive) (cancel-change-group group)))
      (multi-cursor-tests--keys "y z <f5>")
      (should (equal (buffer-string) "ax\nbx")))))

(ert-deftest multi-cursor-tests-input ()
  "Questions are asked once."
  (multi-cursor-tests--check "|ab,c\n!d,e" "M-z ," "|c\n!e")
  (multi-cursor-tests--check "|a\n!b" "C-q C-a" "\^A|a\n\^A!b")
  (multi-cursor-tests--with "|a\n!b"
    (defalias 'multi-cursor-tests-command
      (lambda (char text)
        (interactive "cChar: \nsText: ")
        (insert char text (read-string "Again: "))))
    (multi-cursor-tests--keys "<f5> x y z RET w RET")
    (should (equal (multi-cursor-tests--state) "xyzw|a\nxyzw!b"))))

(ert-deftest multi-cursor-tests-input-prompt ()
  "An answer is used only for the same question."
  (multi-cursor-tests--with "|a\n!b\n!a"
    (defalias 'multi-cursor-tests-command
      (lambda ()
        (interactive)
        (when (eq (char-after) ?a)
          (insert (read-char "A: ")))
        (insert (read-string "B: "))))
    (multi-cursor-tests--keys "<f5> 1 2 RET")
    (should (equal (multi-cursor-tests--state) "12|a\n2!b\n12!a")))
  (multi-cursor-tests--with "|a\n!b\n!a"
    (defalias 'multi-cursor-tests-command
      (lambda ()
        (interactive)
        (insert (read-char (if (eq (char-after) ?a) "A: " "B: ")))))
    (multi-cursor-tests--keys "<f5> 1 2")
    (should (equal (multi-cursor-tests--state) "1|a\n2!b\n1!a"))))

(ert-deftest multi-cursor-tests-input-choice ()
  "`read-multiple-choice' asks once."
  (multi-cursor-tests--with "|a\n!b"
    (defalias 'multi-cursor-tests-command
      (lambda ()
        (interactive)
        (insert (cadr (read-multiple-choice "Which" '((?x "ex") (?y "why"))
                                            nil nil nil)))))
    (dolist (use-short-answers '(nil t))
      (multi-cursor-tests--keys "<f5> y"))
    (should (equal (multi-cursor-tests--state) "whywhy|a\nwhywhy!b"))))

(ert-deftest multi-cursor-tests-input-macro ()
  "A keyboard macro has its own input at each cursor."
  (multi-cursor-tests--with "|1\n!2"
    (defalias 'multi-cursor-tests-command (kmacro "C-q a b"))
    (multi-cursor-tests--keys "<f5>")
    (should (equal (multi-cursor-tests--state) "ab|1\nab!2"))))

(ert-deftest multi-cursor-tests-disabled-command ()
  "A disabled command runs at all cursors after the confirmation."
  (let ((disabled (get 'upcase-region 'disabled)))
    (unwind-protect
        (progn
          (put 'upcase-region 'disabled t)
          (multi-cursor-tests--check "|ab\n!cd" "C-SPC C-e C-x C-u SPC"
                                     "AB|\nCD!"))
      (put 'upcase-region 'disabled disabled))))

(ert-deftest multi-cursor-tests-remove-cursors ()
  "A command can remove cursors."
  (dolist (cursors '("x|a\nb\nc" "x|a\nx!b\nc"))
    (multi-cursor-tests--with "|a\n!b\n!c"
      (defalias 'multi-cursor-tests-command
        (if (string-search "!" cursors)
            (lambda ()
              (interactive)
              (when (length= multi-cursor--cursors 2)
                (multi-cursor-unmark-next))
              (insert "x"))
          (lambda () (interactive) (multi-cursor-mode -1) (insert "x"))))
      (multi-cursor-tests--keys "<f5>")
      (should (equal (multi-cursor-tests--state) cursors)))))

(ert-deftest multi-cursor-tests-vertical-motion ()
  "Cursors keep their column where the window does not show them."
  (multi-cursor-tests--with (concat "a|b\n" (make-string 200 ?\n) "a!b\nab\n")
    (goto-char (point-min))
    (insert "ab\n")
    (goto-char 2)
    (command-execute #'next-line)
    (should (string-prefix-p "ab\na|b" (multi-cursor-tests--state)))
    (should (string-suffix-p "ab\na!b\n" (multi-cursor-tests--state)))))

(ert-deftest multi-cursor-tests-unknown-commands ()
  (let ((calls 0))
    (cl-flet ((check (text expected function)
                (multi-cursor-tests--with text
                  (setq calls 0)
                  (defalias 'multi-cursor-tests-command function)
                  (multi-cursor-tests--keys "<f5>")
                  (should (equal (multi-cursor-tests--state) expected)))))
      ;; No effect.
      (check "|a\n!b" "|a\n!b"
             (lambda () (interactive) (cl-incf calls)))
      (should (= calls 1))
      ;; Motion.
      (check "|ab\n!cd" "a|b\nc!d" (lambda () (interactive) (forward-char)))
      ;; Text.
      (check "|a\n!b" "x|a\nx!b" (lambda () (interactive) (insert "x")))
      ;; A jump.
      (check "a|b\nc!d\ne!f" "|ab\nc!d\ne!f"
             (lambda () (interactive) (goto-char (point-min))))
      ;; An event.
      (should (eq (multi-cursor--command-class #'mouse-set-point) 'once))))
  ;; Remember an effect, and the options.
  (multi-cursor-tests--with "a|b\nc!d"
    (defalias 'multi-cursor-tests-command
      (lambda () (interactive) (beginning-of-line)))
    (multi-cursor-tests--keys "<f5>")
    (should (equal (multi-cursor-tests--state) "|ab\n!cd"))
    (multi-cursor-mode -1)
    (multi-cursor-add 5)
    (multi-cursor-update)
    (should (equal (multi-cursor-tests--state) "|ab\nc!d"))
    (multi-cursor-tests--keys "<f5>")
    (should (equal (multi-cursor-tests--state) "|ab\n!cd")))
  (let ((calls 0))
    (defalias 'multi-cursor-tests-command
      (lambda () (interactive) (cl-incf calls)))
    (let ((multi-cursor-commands-for-all '(multi-cursor-tests-command)))
      (multi-cursor-tests--check "|a\n!b" "<f5>" "|a\n!b"))
    (should (= calls 2))
    (let ((multi-cursor-commands-once '(self-insert-command)))
      (multi-cursor-tests--check "|a\n!b" "x" "x|a\n!b"))))

(ert-deftest multi-cursor-tests-binding-depends-on-point ()
  "A key runs the command that it is bound to at each cursor."
  (let ((mode electric-pair-mode))
    (unwind-protect
        (progn
          (electric-pair-mode 1)
          (multi-cursor-tests--check "(|)\na(!b" "DEL" "|\na!b")
          (multi-cursor-tests--check "a(|b\n(!)" "DEL" "a|b\n!"))
      (electric-pair-mode (if mode 1 -1)))))

(ert-deftest multi-cursor-tests-nested ()
  "M-x and keyboard macros run commands at all cursors."
  (multi-cursor-tests--check "|a b\n!c d" "M-x forward-word RET" "a| b\nc! d")
  (multi-cursor-tests--with "|ab\n!cd"
    (let ((last-kbd-macro (kbd "C-f x")))
      (multi-cursor-tests--keys "C-x e"))
    (should (equal (multi-cursor-tests--state) "ax|b\ncx!d"))))

(ert-deftest multi-cursor-tests-hooks-run-once ()
  (cl-flet ((count-calls (text)
              (let* ((calls 0)
                     (hook (lambda () (cl-incf calls))))
                (multi-cursor-tests--with text
                  (add-hook 'pre-command-hook hook nil t)
                  (add-hook 'post-command-hook hook nil t)
                  (multi-cursor-tests--keys "x"))
                calls)))
    (should (= (count-calls "|a\n!b\n!c") (count-calls "|a\nb\nc")))))

(ert-deftest multi-cursor-tests-point-adjustment ()
  "Point does not stay in invisible text at any cursor."
  (multi-cursor-tests--with "a|bcd\na!bcd"
    (setq buffer-invisibility-spec t)
    (dolist (start '(3 8))
      (put-text-property start (1+ start) 'invisible t))
    (multi-cursor-tests--keys "C-f C-f")
    (let ((others (multi-cursor-positions)))
      (should (= (- (car others) (point)) 5)))))

(ert-deftest multi-cursor-tests-mirror-edit ()
  (multi-cursor-tests--with "(let|) x\n(let!) y\n(foo!) z"
    (put 'multi-cursor-tests-command 'multi-cursor 'edit)
    (unwind-protect
        (progn
          (defalias 'multi-cursor-tests-command
            (lambda ()
              (interactive)
              (save-excursion (goto-char (point-max)) (insert "\nend"))
              (delete-region (- (point) 3) (point))
              (insert "letrec ()")
              (backward-char 1)))
          (multi-cursor-tests--keys "<f5>")
          (should (equal (multi-cursor-tests--state)
                         "(letrec (|)) x\n(letrec (!)) y\n(foo!) z\nend"))
          (multi-cursor-tests--keys "<f6>")
          (should (equal (multi-cursor-tests--state)
                         "(let|) x\n(let!) y\n(foo!) z")))
      (put 'multi-cursor-tests-command 'multi-cursor nil))))

(ert-deftest multi-cursor-tests-completion ()
  (dolist (keys '("TAB" "<f5>"))
    (multi-cursor-tests--with "fo|\nfo!\nba!"
      (defalias 'multi-cursor-tests-command #'completion-at-point)
      (local-set-key (kbd "TAB") #'indent-for-tab-command)
      (setq-local tab-always-indent 'complete
                  indent-line-function (lambda () 'noindent)
                  completion-at-point-functions
                  (list (lambda ()
                          (list (pos-bol) (point) '("foobar" "ba")))))
      (multi-cursor-tests--keys keys)
      (should (equal (multi-cursor-tests--state) "foobar|\nfoobar!\nba!"))
      (multi-cursor-tests--keys "<f6>")
      (should (equal (multi-cursor-tests--state) "fo|\nfo!\nba!")))))

(ert-deftest multi-cursor-tests-indent-c ()
  "Test TAB in C mode if the line of the main cursor needs no change."
  (multi-cursor-tests--with "{\n  a|;\nb;\n}\n"
    (let ((delay-mode-hooks t))
      (c-mode))
    (multi-cursor-add (1+ (pos-bol 2)))
    (multi-cursor-mode)
    (multi-cursor-tests--keys "TAB")
    (should (equal (multi-cursor-tests--state)
                   "{\n  a|;\n  b!;\n}\n"))))

(ert-deftest multi-cursor-tests-mark ()
  (multi-cursor-tests--check "f|oo\nbar\nx" "C-> C->" "f|oo\nb!ar\nx!")
  (multi-cursor-tests--check "foo\nbar\nx|y" "C-u 2 C-<" "f!oo\nb!ar\nx|y")
  (multi-cursor-tests--with "|ab ab ab ab"
    (multi-cursor-tests--keys "C-SPC M-f C->")
    (multi-cursor-skip-next)
    (should (equal (multi-cursor-tests--state) "ab| ab ab! ab"))
    (multi-cursor-mark-next 1)
    (multi-cursor-unmark-next)
    (should (equal (multi-cursor-tests--state) "ab| ab ab! ab"))
    (multi-cursor-unmark-next)
    (should-not multi-cursor-mode)
    (should-error (multi-cursor-unmark-next) :type 'user-error)))

(ert-deftest multi-cursor-tests-mark-all ()
  (multi-cursor-tests--with "ab x\n|ab y\nabc ab"
    (multi-cursor-tests--keys "C-SPC M-f")
    (multi-cursor-mark-all)
    (should (equal (multi-cursor-tests--state) "ab! x\nab| y\nab!c ab!")))
  (multi-cursor-tests--with "ab x\na|b y\nabc ab"
    (call-interactively #'multi-cursor-mark-all-dwim)
    (should (equal (multi-cursor-tests--state) "ab! x\nab| y\nabc ab!")))
  (multi-cursor-tests--with "|a.b\nc.d\ne.f"
    (multi-cursor-mark-all-in-region 1 8 ".")
    (should (equal (multi-cursor-tests--state) "a.|b\nc.!d\ne.f")))
  (dolist (keys '("C-SPC C-n C-n" "C-n C-n C-SPC C-p C-p"))
    (defalias 'multi-cursor-tests-command #'multi-cursor-mark-all-dwim)
    (multi-cursor-tests--with "|a.b\nc.d\ne.f"
      (multi-cursor-tests--keys (concat keys " <f5> . RET"))
      (should (equal (multi-cursor-tests--state) "a.|b\nc.!d\ne.f")))
    (multi-cursor-tests--with "|a.b\nc.d\ne.f"
      (multi-cursor-tests--keys (concat keys " C-u <f5>"))
      (should multi-cursor-mode))))

(ert-deftest multi-cursor-tests-mark-symbols ()
  "Only whole symbols match, also for the commands after the first one."
  (multi-cursor-tests--with "fo|o foobar foo a-foo foo foo"
    (multi-cursor-mark-next-symbol 1)
    (should (equal (multi-cursor-tests--state)
                   "foo| foobar foo! a-foo foo foo"))
    (multi-cursor-tests--keys "C->")
    (multi-cursor-skip-next)
    (should (equal (multi-cursor-tests--state)
                   "foo| foobar foo! a-foo foo foo!"))
    (should-error (multi-cursor-mark-next-symbol 1) :type 'user-error)
    (multi-cursor-mode -1)
    (multi-cursor-tests--keys "C->")
    (should (equal (multi-cursor-tests--state)
                   "foo| foo!bar foo a-foo foo foo")))
  (multi-cursor-tests--with "foo foobar f|oo"
    (multi-cursor-mark-previous-symbol 1)
    (should (equal (multi-cursor-tests--state) "foo! foobar foo|")))
  ;; A symbol without another match does not change the next search.
  (multi-cursor-tests--with "f|oo foobar"
    (should-error (multi-cursor-mark-next-symbol 1) :type 'user-error)
    (multi-cursor-tests--keys "C->")
    (should (equal (multi-cursor-tests--state) "foo| foo!bar"))))

(ert-deftest multi-cursor-tests-keys ()
  (multi-cursor-tests--check "|a\nb\nc" "M-S-<down> C->" "|a\n!b\n!c")
  (multi-cursor-tests--check "a\nb\n|c" "M-S-<up> C-<" "!a\n!b\n|c")
  (multi-cursor-tests--check "|foo bar foo" "M-s m" "foo| bar foo!")
  (multi-cursor-tests--check "a|\nb!\nc!" "C-v x" "ax!\nbx|\ncx!")
  (multi-cursor-tests--check "a|\nb!\nc!" "M-v x" "ax!\nbx!\ncx|"))

(ert-deftest multi-cursor-tests-direction ()
  "`C-.' and `C-,' work in the direction of the last added cursor."
  (multi-cursor-tests--check "|a\nb\nc\nd" "C-> C-." "|a\nb\n!c\nd")
  (multi-cursor-tests--check "|a\nb\nc\nd" "C-> C-> C-," "|a\n!b\nc\nd")
  (multi-cursor-tests--check "a\nb\nc\n|d" "C-< C-." "a\n!b\nc\n|d")
  (multi-cursor-tests--check "a\nb\nc\n|d" "C-< C-< C-," "a\nb\n!c\n|d")
  (multi-cursor-tests--check "a\nb\n|c\nd" "C-> C-< C-," "a\nb\n|c\n!d")
  ;; After the last cursor on one side, go on at the other.
  (multi-cursor-tests--check "a\n|b\nc\nd" "C-> C-> C-< C-, C-,"
                             "a\n|b\n!c\nd")
  ;; Go to the cursors that there are.
  (multi-cursor-tests--check "foo bar foo |foo" "M-s m C-,"
                             "foo bar foo! foo|")
  (multi-cursor-tests--check
   "a\nb\nc|" "C-SPC M-< M-x multi-cursor-edit-lines RET C-," "|a\n!b\nc")
  (multi-cursor-tests--check
   "|a\nb\nc" "C-SPC C-n C-n M-x multi-cursor-edit-lines RET C-," "a\n!b\n|c")
  ;; A cursor inside the region of the main one.
  (multi-cursor-tests--with "|foo bar baz"
    (multi-cursor-tests--keys "C-SPC C-e")
    (multi-cursor-add 5)
    (multi-cursor-update)
    (multi-cursor-tests--keys "C-,")
    (should (equal (multi-cursor-tests--state) "foo bar baz|")))
  ;; A narrowed buffer in which no other cursor is accessible.
  (multi-cursor-tests--with "a\n|b\nc\nd\ne"
    (multi-cursor-tests--keys "C-< C-> C->")
    (save-restriction
      (narrow-to-region (pos-bol) (pos-eol))
      (should-error (multi-cursor-tests--keys "C-,")))
    (multi-cursor-tests--keys "C-,")
    (should (equal (multi-cursor-tests--state) "!a\n|b\n!c\nd\ne")))
  ;; Without cursors, the direction is forgotten.
  (multi-cursor-tests--check "a\n|b\nc\nd" "C-< C-, C-> C-." "a\n|b\nc\n!d")
  (multi-cursor-tests--with "a\n|b\nc"
    (multi-cursor-tests--keys "C-< C-g")
    (multi-cursor-add 5)
    (multi-cursor-update)
    (multi-cursor-tests--keys "C-,")
    (should-not (multi-cursor-positions))))

(ert-deftest multi-cursor-tests-unmark-after-jump ()
  "After a jump, `C-,' removes the main cursor and goes on."
  (multi-cursor-tests--check "|a\nb!\nc!\nd!" "C-v C-," "!a\nb\nc|\nd!")
  (multi-cursor-tests--check "|a\nb!\nc!\nd!" "C-v C-, C-," "!a\nb\nc\nd|")
  (multi-cursor-tests--check "|a\nb!\nc!\nd!" "M-v C-," "!a\nb!\nc|\nd")
  ;; Adding a cursor ends that.
  (multi-cursor-tests--check "|a\nb\nc\nd" "C-> C-> C-v C-> C-,"
                             "!a\n|b\n!c\nd"))

(ert-deftest multi-cursor-tests-mark-more ()
  (let ((keys "M-x multi-cursor-mark-more RET"))
    (multi-cursor-tests--check "a\n|b\nc\nd" (concat keys " <right> <up>")
                               "!a\n|b\nc\n!d")
    ;; An `<up>' that fails does not change the direction.
    (multi-cursor-tests--with "|a\nb\nc"
      (should-error (multi-cursor-tests--keys (concat keys " <down> <up>")))
      (multi-cursor-tests--keys "C-,")
      (should (equal (multi-cursor-tests--state) "|a\n!b\nc")))))

(ert-deftest multi-cursor-tests-keymap-precedence ()
  "The keys take precedence over a minor mode that is loaded later."
  (multi-cursor-tests--with "|a\nb"
    (let ((minor-mode-map-alist
           `((abbrev-mode . ,(define-keymap "C-," #'ignore))
             ,@minor-mode-map-alist))
          (abbrev-mode t))
      (multi-cursor-mark-next 1)
      (should (eq (key-binding (kbd "C-,")) 'multi-cursor-unmark))
      ;; A clone shares the list of keymaps.
      (push (cons 'ignore (make-sparse-keymap))
            minor-mode-overriding-map-alist)
      (kill-buffer (clone-indirect-buffer " *clone*" nil))
      (should (eq (key-binding (kbd "C-,")) 'multi-cursor-unmark))
      (multi-cursor-mode -1)
      (should (eq (key-binding (kbd "C-,")) 'ignore)))))

(ert-deftest multi-cursor-tests-toggle-at-mouse ()
  (multi-cursor-tests--with "a|b cd ef"
    (cl-flet ((click (position)
                (multi-cursor-toggle-at-mouse
                 `(mouse-1 (,(selected-window) ,position (0 . 0) 0)))))
      (click 5)
      (click 8)
      (should (equal (multi-cursor-tests--state) "a|b c!d e!f"))
      (click 5)
      (should (equal (multi-cursor-tests--state) "a|b cd e!f"))
      (click 2)
      (should (equal (multi-cursor-tests--state) "a|b cd e!f"))
      (click 8)
      (should-not multi-cursor-mode)
      ;; `C-,' removes the cursor that was added last.
      (click 5)
      (click 1)
      (multi-cursor-tests--keys "C-,")
      (should (equal (multi-cursor-tests--state) "a|b c!d ef"))
      (click 1)
      (click 1)
      (multi-cursor-tests--keys "C-,")
      (should-not multi-cursor-mode))))

(ert-deftest multi-cursor-tests-cycle ()
  "The main cursor changes place with another one."
  (multi-cursor-tests--with "|ab\n!cd\n!ef"
    (multi-cursor-tests--keys "M-d x")
    (multi-cursor-next-cursor)
    (should (equal (multi-cursor-tests--state) "x!\nx|\nx!"))
    (multi-cursor-tests--keys "C-y")
    (should (equal (multi-cursor-tests--state) "xab!\nxcd|\nxef!"))
    (multi-cursor-previous-cursor)
    (multi-cursor-previous-cursor)
    (should (equal (multi-cursor-tests--state) "xab!\nxcd!\nxef|"))
    (multi-cursor-next-cursor)
    (should (equal (multi-cursor-tests--state) "xab|\nxcd!\nxef!"))
    (multi-cursor-tests--keys "<f6> <f6> <f6>")
    (should (equal (buffer-string) "ab\ncd\nef")))
  ;; All cursors yank a kill that was made before the change.
  (multi-cursor-tests--with "|a\n!b"
    (multi-cursor-tests--keys "M-d")
    (kill-new "new")
    (multi-cursor-next-cursor)
    (multi-cursor-tests--keys "C-y")
    (should (equal (multi-cursor-tests--state) "new!\nnew|"))))

(ert-deftest multi-cursor-tests-inside-deleted-text ()
  "A command does not run at a cursor inside text that another one deleted."
  (multi-cursor-tests--check "a|b!c\nfoo" "C-k" "a|\nfoo")
  (multi-cursor-tests--check "a!b|c\nfoo" "C-k" "a|\nfoo")
  (multi-cursor-tests--check "a|b!c\nfoo\nbar" "C-S-<backspace>" "|foo\nbar")
  (multi-cursor-tests--check "|ab!cd efg hij" "M-d" "| efg hij")
  (multi-cursor-tests--check "!ab|cd!ef gh" "M-d" "| gh")
  (multi-cursor-tests--check "ab!cd|" "M-DEL" "|")
  ;; At the edge of the deleted text it does.
  (multi-cursor-tests--check "|a!bc" "C-d" "|c")
  (multi-cursor-tests--check "|ab\n!cd\nef" "C-S-<backspace>" "|ef")
  ;; Changing text is not deleting it.
  (multi-cursor-tests--check "|abc!def" "M-u" "ABCDEF|"))

(ert-deftest multi-cursor-tests-overlapping-regions ()
  "All text of regions that overlap is deleted."
  (multi-cursor-tests--check "!1a\n|2b\n3c\n4d\n5e\n"
                             "S-<down> S-<down> C-w" "|4d\n5e\n")
  (multi-cursor-tests--check "1a\n2b\n!3c\n|4d\n5e\n"
                             "S-<up> S-<up> C-w" "|4d\n5e\n")
  ;; An outer region does not hide a cursor inside the deleted text.
  (multi-cursor-tests--check "|aa !(b !(c) d\n e) z\nrest" "C-SPC C-M-f C-k"
                             "aa|\n e)!\nrest")
  ;; Typing can delete the region.
  (delete-selection-mode 1)
  (unwind-protect
      (multi-cursor-tests--check "|aa !(b !(c) d) z" "C-SPC C-M-f x"
                                 "x| x! z")
    (delete-selection-mode -1)))

(ert-deftest multi-cursor-tests-cycle-spacing ()
  (dolist (text '("a  |  b\nc     ! d" "a  !  b\nc     | d"))
    (multi-cursor-tests--with text
      (multi-cursor-tests--keys "M-SPC M-SPC")
      (should (equal (buffer-string) "ab\ncd")))
    (multi-cursor-tests--with text
      (multi-cursor-tests--keys "M-SPC M-SPC M-SPC")
      (should (equal (multi-cursor-tests--state) text)))))

(ert-deftest multi-cursor-tests-narrowed ()
  "Cursors outside the accessible portion stay, and do not take part."
  (multi-cursor-tests--with "|foo foo\n\nfoo foo\n"
    (multi-cursor-tests--keys "C-SPC M-f")
    (multi-cursor-mark-all)
    (narrow-to-region 1 9)
    (should-error (multi-cursor-mark-next 1) :type 'user-error)
    (multi-cursor-next-cursor)
    (multi-cursor-next-cursor)
    (should (= (point) 4))
    (multi-cursor-unmark-next)
    (should-error (multi-cursor-next-cursor) :type 'user-error)
    (widen)
    (should (equal (multi-cursor-tests--state) "foo| foo\n\nfoo! foo!\n"))))

(ert-deftest multi-cursor-tests-invisible-text ()
  "The main cursor stays in invisible text that it is moved to."
  (let ((map (define-keymap :parent multi-cursor-tests-map
               "<f9>" #'multi-cursor-next-cursor
               "<f10>" (lambda () (interactive)
                         (multi-cursor-mark-all-in-region 1 (point-max)
                                                          "foo")))))
    (multi-cursor-tests--with "|a\nb foo c foo d\ne"
      (use-local-map map)
      (put-text-property 3 17 'invisible t)
      (multi-cursor-tests--keys "<f10>")
      (should (equal (multi-cursor-tests--state) "a\nb foo| c foo! d\ne"))
      (multi-cursor-tests--keys "<f9>")
      (should (equal (multi-cursor-tests--state) "a\nb foo! c foo| d\ne"))
      (should (= (mark) 11)))))

(ert-deftest multi-cursor-tests-folded-text ()
  "Folds are opened where there is a cursor, and only there."
  (multi-cursor-tests--with "* |a\nfoo\n* b\nx foo\n* c\nbar\n"
    (outline-mode)
    (outline-hide-body)
    (multi-cursor-mark-next 2)
    (should (equal (multi-cursor-positions) '(11 21)))
    (should (invisible-p 5))
    (multi-cursor-mode -1)
    (goto-char 4)
    (multi-cursor-add 12)
    (should (invisible-p 13))
    (multi-cursor-mode -1)
    (multi-cursor-mark-all-in-region 1 (point-max) "foo")
    (should-not (invisible-p 5))
    (should-not (invisible-p 15))
    (should (invisible-p 23))
    (should-not (seq-some (lambda (overlay)
                            (overlay-get overlay 'isearch-invisible))
                          (overlays-in 1 (point-max))))
    ;; A place without a region.
    (multi-cursor-mode -1)
    (multi-cursor-add 24)
    (should-not (invisible-p 23))))

(ert-deftest multi-cursor-tests-hidden-markup ()
  "A line that starts with invisible text is not a folded one."
  (multi-cursor-tests--with "a|b\n[[link]] cd\nef"
    (put-text-property 4 6 'invisible t)
    (multi-cursor-mark-next 2)
    (should (equal (multi-cursor-positions) '(7 17)))))

(ert-deftest multi-cursor-tests-undo-mark-hook ()
  "Undo deactivates the region like a command does."
  (multi-cursor-tests--with "|ab\n!cd"
    (multi-cursor-tests--keys "C-SPC M-f")
    (let* ((calls 0)
           (deactivate-mark-hook (list (lambda () (cl-incf calls)))))
      (multi-cursor--undo (cdr (multi-cursor--snapshot)))
      (should (= calls 1))
      (should-not mark-active))))

(ert-deftest multi-cursor-tests-undo-saved-list ()
  "The ids from an undo list of another session are not used again."
  (multi-cursor-tests--with "|a\n!b\nc\nd"
    (let ((id (multi-cursor--id (car multi-cursor--cursors))))
      (multi-cursor--undo `((1) (,id 3) (,(+ id 2) 5)))
      (multi-cursor-add 7)
      (multi-cursor-update)
      (should (equal (sort (mapcar #'multi-cursor--id multi-cursor--cursors))
                     (list id (+ id 2) (+ id 3)))))))

(ert-deftest multi-cursor-tests-quit-in-other-buffer ()
  "Quitting at a cursor in another buffer leaves the cursors here."
  (multi-cursor-tests--with "|a\n!b\n!c"
    (let ((buffer (current-buffer))
          (count 0))
      (with-temp-buffer
        (let ((other (current-buffer)))
          (with-current-buffer buffer
            (defalias 'multi-cursor-tests-command
              (lambda ()
                (interactive "*")
                (insert "x")
                (when (= (cl-incf count) 2)
                  (set-buffer other)
                  (signal 'quit nil))))
            (condition-case nil
                (command-execute 'multi-cursor-tests-command)
              (quit nil)))))
      (dolist (cursor (buffer-local-value 'multi-cursor--cursors buffer))
        (should (eq (marker-buffer (multi-cursor--point cursor)) buffer))))))

(ert-deftest multi-cursor-tests-undo-narrowed ()
  "Undo puts back a cursor that is outside the accessible portion."
  (multi-cursor-tests--with "|a\n!b\n!c"
    (multi-cursor-tests--keys "x")
    (multi-cursor--delete (car (last multi-cursor--cursors)))
    (multi-cursor-update)
    (narrow-to-region 1 6)
    (undo-boundary)
    (ignore-errors (undo-only))
    (widen)
    (should (= (length multi-cursor--cursors) 2))))

(ert-deftest multi-cursor-tests-hidden-lines-narrowed ()
  (multi-cursor-tests--with "|a\n\n\n\n\n\n\n\n!b\n"
    (multi-cursor-hide-unmatched-lines-mode)
    (narrow-to-region 1 3)
    (multi-cursor-mode -1)
    (widen)
    (should-not (overlays-in (point-min) (point-max)))))

(ert-deftest multi-cursor-tests-killed-rectangle-stays ()
  "The kills become a rectangle only if the cursors have killed text."
  (let ((killed-rectangle '("my")))
    (multi-cursor-tests--with "|ab\n!cd"
      (multi-cursor-tests--keys "x")
      (kill-new "other")
      (multi-cursor-mode -1)
      (should (equal killed-rectangle '("my"))))
    (multi-cursor-tests--with "|ab\n!cd"
      (multi-cursor-tests--keys "M-d")
      (multi-cursor-mode -1)
      (should (equal killed-rectangle '("ab" "cd"))))))

(ert-deftest multi-cursor-tests-mark-all-dwim-once ()
  "Parts of other symbols are matches only if the command is repeated."
  (multi-cursor-tests--with "x |foo y\nfoobar\n"
    (multi-cursor-mark-all-dwim nil)
    (should (equal (multi-cursor-tests--state) "x foo| y\nfoobar\n"))
    (multi-cursor-mark-all-dwim nil)
    (should (equal (multi-cursor-tests--state) "x foo| y\nfoo!bar\n"))))

(ert-deftest multi-cursor-tests-kills-of-two-buffers ()
  "Cursors yank what was killed in another buffer that has cursors too."
  (multi-cursor-tests--with "|1 a\n!2 b"
    (multi-cursor-tests--keys "M-d")
    (let ((buffer (current-buffer)))
      (multi-cursor-tests--with "|one\n!two"
        (multi-cursor-tests--keys "M-d")
        (defalias 'multi-cursor-tests-command
          (lambda () (interactive) (switch-to-buffer buffer)))
        (execute-kbd-macro (kbd "<f5>"))
        (should (eq (current-buffer) buffer))
        (multi-cursor-tests--keys "C-y")
        (should (equal (buffer-string) "one a\none b"))))))

(ert-deftest multi-cursor-tests-paste-changes ()
  "The others paste the last text that the command got at the main cursor."
  (let ((clips '("clip1" "clip2")))
    (multi-cursor-tests--with "|a\n!b"
      (defalias 'multi-cursor-tests-command
        (lambda ()
          (interactive "*")
          (when clips (current-kill 0))
          (insert (current-kill 0))))
      (let ((interprogram-paste-function (lambda () (pop clips))))
        (multi-cursor-tests--keys "<f5>"))
      (should (equal (buffer-string) "clip2a\nclip2b"))))
  ;; The clipboard has the same text only once.
  (let ((clips '("clip")))
    (multi-cursor-tests--with "|a\n!b"
      (kill-new "old")
      (defalias 'multi-cursor-tests-command
        (lambda ()
          (interactive "*")
          (current-kill 0)
          (insert (current-kill 0) (current-kill 1 t))))
      (let ((interprogram-paste-function (lambda () (pop clips))))
        (multi-cursor-tests--keys "<f5>"))
      (should (equal (buffer-string) "clipolda\nclipoldb")))))

(ert-deftest multi-cursor-tests-completion-deactivates ()
  "Completion deactivates all regions, like other changes."
  (multi-cursor-tests--with "|a fo\n!b fo"
    (setq-local completion-at-point-functions
                (list (lambda ()
                        (list (- (point) 2) (point) '("foobar")))))
    (multi-cursor-tests--keys "C-SPC C-e C-M-i")
    (should (equal (multi-cursor-tests--state) "a foobar|\nb foobar!"))
    (should-not (multi-cursor--active (car multi-cursor--cursors)))))

(ert-deftest multi-cursor-tests-rectangle-mark-mode ()
  (dolist (text '("|ab\n!cd" "|ab\n!cd\n!ef"))
    (multi-cursor-tests--with text
      (multi-cursor-tests--keys "C-x SPC")
      (should rectangle-mark-mode))))

(ert-deftest multi-cursor-tests-read-event-timeout ()
  "An event that was read with a prompt and a timeout is an answer."
  (multi-cursor-tests--with "|a\n!b"
    (defalias 'multi-cursor-tests-command
      (lambda () (interactive "*") (insert (read-event "Event: " nil 5))))
    (let ((unread-command-events (list ?w)))
      (command-execute 'multi-cursor-tests-command))
    (should (equal (buffer-string) "wa\nwb"))))

(ert-deftest multi-cursor-tests-cycle-hooks ()
  "The hooks run if only one of the two regions is active."
  (multi-cursor-tests--with "|ab\n!cd"
    (multi-cursor-tests--keys "C-SPC M-f")
    (setf (multi-cursor--active (car multi-cursor--cursors)) nil)
    (let* ((calls nil)
           (activate-mark-hook (list (lambda () (push 'on calls))))
           (deactivate-mark-hook (list (lambda () (push 'off calls)))))
      (multi-cursor-next-cursor)
      (multi-cursor-next-cursor)
      (should (equal calls '(on off))))))

(ert-deftest multi-cursor-tests-edit-lines ()
  (multi-cursor-tests--with "a|bcd\ne\nfghi"
    (multi-cursor-tests--keys "C-SPC C-n C-n C-f")
    (multi-cursor-edit-lines)
    (should (equal (multi-cursor-tests--state) "ab!cd\ne!\nfg|hi")))
  (multi-cursor-tests--with "ab|cd\ne\nfghi"
    (multi-cursor-tests--keys "C-SPC C-n C-n C-b C-b C-f C-f")
    (goto-char (point-max))
    (backward-char 2)
    (activate-mark)
    (multi-cursor-edit-lines '(4))
    (should (equal (multi-cursor-tests--state) "ab!cd\ne !\nfg|hi"))))

(ert-deftest multi-cursor-tests-edit-lines-folded-text ()
  "Folded lines get no cursor, and the command ends."
  (pcase-dolist (`(,text ,folds ,down ,up)
                 ;; Whole lines, the text between braces, the newlines, the
                 ;; end of the buffer, and headings with hidden markup.
                 '(("|* one\nbody\nbody\n* two\n* three" ((6 . 16)) (1 4) (4 5))
                   ("|f () {\n  a\n}\ng () {\n  b\n}\nend" ((7 . 12) (20 . 25)) (1 4) (4 7))
                   ("|one\ntwo\nthree\nfour" ((5 . 9)) (1 2) (2 4))
                   ("|one\ntwo\nthree\nfour" ((4 . 5) (8 . 9)) (1) (4))
                   ("|one\ntwo\nthree" ((9 . 14)) (1 2) (2))
                   ("|# a\nbody\n# b\nbody\n# c"
                    ((1 . 3) (4 . 9) (10 . 12) (13 . 18) (19 . 21))
                    (1 3) (3 5))))
    (dolist (spec '(t ((fold . t)) (fold)))
      (dolist (from-top '(nil t))
        (multi-cursor-tests--with text
          (setq buffer-invisibility-spec spec)
          (pcase-dolist (`(,start . ,end) folds)
            (overlay-put (make-overlay start end) 'invisible 'fold))
          (push-mark (if from-top (point-max) (point-min)) t t)
          (goto-char (if from-top (point-min) (point-max)))
          (beginning-of-line)
          (forward-char 3)
          (let ((added 0))
            (cl-letf* ((add (symbol-function 'multi-cursor-add))
                       ((symbol-function 'multi-cursor-add)
                        (lambda (&rest args)
                          (when (> (cl-incf added) 10)
                            (error "The command does not end"))
                          (apply add args))))
              (multi-cursor-edit-lines)))
          (should (equal (sort (mapcar (lambda (cursor)
                                         (goto-char
                                          (multi-cursor--point cursor))
                                         (forward-visible-line 0)
                                         (line-number-at-pos))
                                       multi-cursor--cursors)
                               #'<)
                         (if from-top up down))))))))

(ert-deftest multi-cursor-tests-mark-folded-block ()
  "The last line of a block is no line of its own if the newline is hidden."
  (multi-cursor-tests--with "|f () {\n  a\n}\ng () {\n  b\n}\nend"
    (setq buffer-invisibility-spec '((fold . t)))
    (overlay-put (make-overlay 7 12) 'invisible 'fold)
    (overlay-put (make-overlay 20 25) 'invisible 'fold)
    (multi-cursor-mark-next 1)
    (should (equal (mapcar #'multi-cursor--point multi-cursor--cursors)
                   (list (copy-marker 14))))
    (multi-cursor-quit)
    (goto-char 27)
    (multi-cursor-mark-previous 1)
    (should (equal (mapcar #'multi-cursor--point multi-cursor--cursors)
                   (list (copy-marker 14))))))

(ert-deftest multi-cursor-tests-commands ()
  (multi-cursor-tests--with "a!=1\nabc|=2\nab!=3"
    (multi-cursor-align)
    (should (equal (multi-cursor-tests--state) "a  !=1\nabc|=2\nab !=3")))
  (multi-cursor-tests--with "a!\nb|\nc!"
    (multi-cursor-insert-numbers 9)
    (should (equal (multi-cursor-tests--state) "a9!\nb10|\nc11!")))
  (multi-cursor-tests--with "1!\n2|\n3!"
    (multi-cursor-insert-letters 0)
    (should (equal (multi-cursor-tests--state) "1a!\n2b|\n3c!"))
    (multi-cursor-insert-letters 25)
    (should (equal (multi-cursor-tests--state) "1az!\n2baa|\n3cab!"))
    (multi-cursor-insert-letters 701)
    (should (equal (multi-cursor-tests--state) "1azzz!\n2baaaaa|\n3cabaab!")))
  (multi-cursor-tests--with "a!b\na|b"
    (should-error (progn (multi-cursor-mode -1) (multi-cursor-align))
                  :type 'user-error))
  (multi-cursor-tests--with "|a.b.c"
    (multi-cursor-tests--keys "C-SPC C-f")
    (multi-cursor-add 4 3)
    (multi-cursor-add 6 5)
    (multi-cursor-update)
    (multi-cursor-reverse-regions)
    (should (equal (multi-cursor-tests--state) "c|.b!.a!"))
    (should (use-region-p)))
  (multi-cursor-tests--with "|pear, fig, apple"
    (multi-cursor-tests--keys "C-SPC M-f")
    (multi-cursor-add 10 7)
    (multi-cursor-add 12 17)
    (multi-cursor-update)
    (multi-cursor-sort-regions)
    (should (equal (multi-cursor-tests--state) "apple|, fig!, !pear"))
    (should (use-region-p))
    (multi-cursor-tests--keys "C-w")
    (should (equal (multi-cursor-tests--state) "|, !, !"))))

(defun multi-cursor-tests--add-regions (&rest regions)
  "Add cursors at the ends of REGIONS, conses of their start and end."
  (pcase-dolist (`(,start . ,end) regions)
    (multi-cursor-add end start))
  (multi-cursor-update))

(ert-deftest multi-cursor-tests-rearrange-regions ()
  "Only the active regions change, and all of them or none."
  ;; The main region is empty.
  (multi-cursor-tests--with "|, b, a"
    (push-mark nil t t)
    (multi-cursor-tests--add-regions '(3 . 4) '(6 . 7))
    (multi-cursor-sort-regions)
    (should (equal (multi-cursor-tests--state) "|, a!, b!"))
    (multi-cursor-reverse-regions)
    (should (equal (multi-cursor-tests--state) "b|, a!, !")))
  ;; Cursors without a region, one of them the main one.
  (multi-cursor-tests--with "x|x c! b a"
    (multi-cursor-tests--add-regions '(6 . 7) '(8 . 9))
    (multi-cursor-sort-regions)
    (should (equal (multi-cursor-tests--state) "x|x c! a! b!"))
    (should-not mark-active))
  (multi-cursor-tests--with "|b a"
    (multi-cursor-tests--add-regions '(1 . 2))
    (should-error (multi-cursor-sort-regions) :type 'user-error))
  (multi-cursor-tests--with "|one\ntwo\nthree\nfour"
    (multi-cursor-tests--keys "C-> C-> C-SPC C-n C-n")
    (let ((state (multi-cursor-tests--state)))
      (should-error (multi-cursor-reverse-regions) :type 'user-error)
      (should (equal (multi-cursor-tests--state) state))))
  (multi-cursor-tests--with "|c b a"
    (put-text-property 3 4 'read-only t)
    (multi-cursor-tests--keys "C-SPC C-f")
    (multi-cursor-tests--add-regions '(3 . 4) '(6 . 5))
    (should-error (multi-cursor-sort-regions) :type 'text-read-only)
    (should (equal (multi-cursor-tests--state) "c| b! !a"))
    (should (use-region-p))
    (let ((inhibit-read-only t))
      (multi-cursor-tests--keys "C-w")
      (should (equal (multi-cursor-tests--state) "| ! !")))))

(ert-deftest multi-cursor-tests-insert-with-regions ()
  "Inserting text at all cursors deactivates all regions."
  (multi-cursor-tests--with "|ab one ab two"
    (delete-selection-mode 1)
    (unwind-protect
        (progn
          (keymap-set multi-cursor-tests-map "<f5>"
                      #'multi-cursor-insert-letters)
          (multi-cursor-tests--keys "C-SPC M-f C-> <f5> q")
          (should (equal (multi-cursor-tests--state) "abaq| one abbq! two")))
      (keymap-set multi-cursor-tests-map "<f5>" #'multi-cursor-tests-command)
      (delete-selection-mode -1))))

(ert-deftest multi-cursor-tests-repeat ()
  "`repeat' runs where the repeated command does."
  (multi-cursor-tests--check "|a\nb!\nc!\nd!" "C-v C-x z" "!a\nb!\nc|\nd!")
  (multi-cursor-tests--check "|a\nb!\nc!\nd!" "C-v C-x z z" "!a\nb!\nc!\nd|")
  (multi-cursor-tests--check "|abcd\n!abcd" "C-d C-x z z" "|d\n!d")
  (keymap-set multi-cursor-tests-map "<f5>" #'multi-cursor-insert-letters)
  (unwind-protect
      (multi-cursor-tests--check "1|\n2!\n3!" "<f5> C-x z z"
                                 "1aaa|\n2bbb!\n3ccc!")
    (keymap-set multi-cursor-tests-map "<f5>" #'multi-cursor-tests-command)))

(ert-deftest multi-cursor-tests-repeat-complex-command ()
  (dolist (test '(("|ab\n!cd" ((forward-char 1)) "a|b\nc!d")
                  ("|ab\nc!d" ((goto-char 2)) "a|b\nc!d")
                  ("|ab\n!cd" ((multi-cursor-insert-letters 0))
                   "a|ab\nb!cd")))
    (multi-cursor-tests--with (car test)
      (let ((command-history (copy-tree (cadr test))))
        (multi-cursor-tests--keys "C-x M-: RET")
        (should (equal (multi-cursor-tests--state) (nth 2 test))))))
  ;; A quit leaves the command itself in the history.
  (multi-cursor-tests--with "|ab\n!cd"
    (let ((command-history (list (list 'repeat-complex-command 1))))
      (condition-case nil (multi-cursor-tests--keys "C-x M-: C-g") (quit nil))
      (should (equal (multi-cursor-tests--state) "|ab\n!cd")))))

(ert-deftest multi-cursor-tests-macro-counter ()
  "\\`F3' inserts the counter of a macro at all cursors."
  (multi-cursor-tests--with "a|\nb!"
    (setq kmacro-counter 0)
    (let ((defining-kbd-macro nil))
      (multi-cursor-tests--keys "<f3>"))
    (should (equal (multi-cursor-tests--state) "a0|\nb1!"))))

(ert-deftest multi-cursor-tests-hide-lines ()
  (multi-cursor-tests--with "1\n2\n3|\n4\n5\n6\n7\n8!\n9"
    (let ((multi-cursor-hide-unmatched-lines-context 1))
      (multi-cursor-hide-unmatched-lines-mode 1)
      (should (equal (cl-loop for position from (point-min) to (1- (point-max))
                              unless (or (invisible-p position)
                                         (eq (char-after position) ?\n))
                              collect (char-after position))
                     (list ?2 ?3 ?4 ?7 ?8 ?9)))
      (multi-cursor-tests--keys "C-g")
      (should-not multi-cursor-hide-unmatched-lines-mode)
      (should-not (invisible-p 1)))))

(ert-deftest multi-cursor-tests-narrowing ()
  (multi-cursor-tests--with "a!b\nc|d\ne!f"
    (narrow-to-region 4 6)
    (multi-cursor-tests--keys "x")
    (widen)
    (should (equal (multi-cursor-tests--state) "a!b\ncx|d\ne!f"))))

(ert-deftest multi-cursor-tests-narrowing-numbers ()
  "Cursors outside of the accessible portion are not counted."
  (multi-cursor-tests--with "!a\n|b\n!c\n"
    (narrow-to-region 3 7)
    (multi-cursor-insert-numbers 0)
    (widen)
    (should (equal (multi-cursor-tests--state) "!a\n0|b\n1!c\n"))))

(ert-deftest multi-cursor-tests-narrowing-command ()
  "A command that narrows does not move the cursors outside."
  (defalias 'multi-cursor-tests-command
    (lambda ()
      (interactive)
      (forward-char)
      (narrow-to-region (pos-bol) (pos-eol))))
  (multi-cursor-tests--with "|ab\n!cd\n!ef"
    (multi-cursor-tests--keys "<f5>")
    (widen)
    (should (equal (multi-cursor-tests--state) "a|b\n!cd\n!ef"))))

(ert-deftest multi-cursor-tests-indirect-buffer ()
  "Cursors do not leak into a clone of the buffer."
  (multi-cursor-tests--with "a|b\nc!d"
    (let ((clone (make-indirect-buffer (current-buffer) " *clone*" t)))
      (unwind-protect
          (with-current-buffer clone
            (should-not multi-cursor-mode)
            (should-not (overlays-in (point-min) (point-max)))
            (switch-to-buffer clone t t)
            (goto-char (point-min))
            (multi-cursor-tests--keys "x")
            (should (equal (buffer-string) "xab\ncd")))
        (kill-buffer clone)))))

(ert-deftest multi-cursor-tests-major-mode ()
  (multi-cursor-tests--with "a|b\nc!d"
    (text-mode)
    (should-not multi-cursor-mode)
    (should-not (overlays-in (point-min) (point-max)))))

(provide 'multi-cursor-tests)

;;; multi-cursor-tests.el ends here
