;;; callproc-tests.el --- callproc.c tests -*- lexical-binding: t -*-

;; Copyright (C) 2016-2027 Free Software Foundation, Inc.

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
;;
;; Unit tests for src/callproc.c.

;;; Code:

(require 'ert)
(require 'ert-x)
(require 'seq)
(eval-when-compile (require 'cl-lib))

(ert-deftest initial-environment-preserved ()
  "Check that `initial-environment' is not modified by Emacs (Bug #10980)."
  (skip-unless (eq system-type 'windows-nt))
  (cl-destructuring-bind (initial-shell shell)
      (with-temp-buffer
        (let ((process-environment (cons "SHELL" process-environment)))
          (call-process (expand-file-name invocation-name invocation-directory)
                        nil t nil
                        "--batch" "-Q" "--eval"
                        (prin1-to-string
                         '(progn (prin1 (getenv-internal "SHELL" initial-environment))
                                 (prin1 (getenv-internal "SHELL"))))))
        (split-string-and-unquote (buffer-string)))
    (should (equal initial-shell "nil"))
    (should-not (equal initial-shell shell))))

(ert-deftest call-process-w32-debug-spawn-error ()
  "Check that debugger runs on `call-process' failure (Bug#33016)."
  (skip-unless (eq system-type 'windows-nt))
  (let* ((debug-on-error t)
         (have-called-debugger nil)
         (debugger (lambda (&rest _)
                     (setq have-called-debugger t)
                     ;; Allow entering the debugger later in the same
                     ;; test run, before going back to the command
                     ;; loop.
                     (setq internal-when-entered-debugger -1))))
    (should (eq :got-error ;; NOTE: `should-error' would inhibit debugger.
                (condition-case-unless-debug ()
                    ;; On MS-Windows, "nul.FOO" resolves to the null
                    ;; device, and thus acts like an always-empty
                    ;; file, for any FOO, in any directory.  So
                    ;; c:/null.exe passes Emacs's test for the file's
                    ;; existence, and ensures we hit an error in the
                    ;; w32 process spawn code.
                    (call-process "c:/nul.exe")
                  (error :got-error))))
    (should have-called-debugger)))

(ert-deftest call-process-region-entire-buffer-with-delete ()
  "Check that Bug#40576 is fixed."
  (let ((emacs (expand-file-name invocation-name invocation-directory)))
    (skip-unless (file-executable-p emacs))
    (with-temp-buffer
      (insert "Buffer contents\n")
      (should
       (eq (call-process-region nil nil emacs :delete nil nil "--version") 0))
      (should (eq (buffer-size) 0)))))

;;; Calls in a thread other than the main one.

(defun callproc-tests--start (&rest args)
  "Call `call-process' with ARGS in a new thread, and return the thread.
Return when the program was started, or when the thread ended."
  (let* ((started nil)
         (thread (make-thread (lambda ()
                                (setq started t)
                                (apply #'call-process args)))))
    (while (not started)
      (thread-yield))
    (thread-yield)
    thread))

(defconst callproc-tests--await
  "i=0; while ! test -e \"$0\"; do
     i=$((i + 1)); test $i -gt 500 && exit 99; sleep 0.01
   done; "
  "Shell script that waits until the file $0 exists.
It exits with status 99 if that takes too long.")

(defmacro callproc-tests--with-file (file &rest body)
  "Run BODY with FILE bound to the name of a file that does not exist."
  (declare (indent 1))
  `(ert-with-temp-directory dir
     (let ((,file (expand-file-name "file" dir)))
       ,@body)))

(ert-deftest call-process-thread-lets-others-run ()
  "The main thread runs while another thread waits for a program."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (not (eq system-type 'windows-nt))))
  (dolist (destination `(t nil (:file ,null-device) (t nil)))
    (callproc-tests--with-file file
      (with-temp-buffer
        (let ((thread (callproc-tests--start
                       "sh" nil destination nil "-c"
                       (concat callproc-tests--await "echo out; exit 3")
                       file)))
          (write-region "" nil file nil 'silent)
          (should (equal (thread-join thread) 3))
          (should (equal (buffer-string)
                         (if (member destination '(t (t nil)))
                             "out\n"
                           ""))))))))

(ert-deftest call-process-thread-closed-output ()
  "The main thread runs while a program that closed its output goes on."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (not (eq system-type 'windows-nt))))
  (callproc-tests--with-file file
    (with-temp-buffer
      (let ((thread (callproc-tests--start
                     "sh" nil t nil "-c"
                     (concat "echo out; exec >&- 2>&-; "
                             callproc-tests--await "exit 3")
                     file)))
        (with-timeout (5) (while (= (buffer-size) 0) (sleep-for 0.01)))
        (should (equal (buffer-string) "out\n"))
        (write-region "" nil file nil 'silent)
        (should (equal (thread-join thread) 3))))))

(ert-deftest call-process-threads-at-once ()
  "Several threads can wait for a program at the same time."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (not (eq system-type 'windows-nt))))
  (ert-with-temp-directory dir
    (let* ((buffers (mapcar (lambda (_) (generate-new-buffer " *callproc*"))
                            (number-sequence 0 3)))
           (threads
            (seq-map-indexed
             (lambda (buffer i)
               ;; Each program ends only after all have started.
               (callproc-tests--start
                "sh" nil buffer nil "-c"
                (concat "touch \"$1/$2\"; for n in 0 1 2 3; do set -- \"$1\" $2; "
                        "i=0; while ! test -e \"$1/$n\"; do i=$((i + 1)); "
                        "test $i -gt 500 && exit 99; sleep 0.01; done; done; "
                        "echo $2; exit $2")
                "sh" dir (number-to-string i)))
             buffers)))
      (unwind-protect
          (progn
            (should (equal (mapcar #'thread-join threads) '(0 1 2 3)))
            (should (equal (mapcar (lambda (buffer)
                                     (with-current-buffer buffer
                                       (buffer-string)))
                                   buffers)
                           '("0\n" "1\n" "2\n" "3\n"))))
        (mapc #'kill-buffer buffers)))))

(ert-deftest call-process-thread-point-moves ()
  "Output stays in one piece when other threads move point or insert."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (not (eq system-type 'windows-nt))))
  ;; `call-process' inserts output in pieces of at most 64 KiB, and the
  ;; first ones are smaller.
  (let ((lines 40) (line (make-string 2000 ?.)))
    (with-temp-buffer
      (let* ((buffer (current-buffer))
             (threads
              (mapcar (lambda (name)
                        (callproc-tests--start
                         "sh" nil buffer nil "-c"
                         (format "i=0; while test $i -lt %d; do
                                    echo \"$0$i$1\"; i=$((i + 1)); sleep 0.005
                                  done"
                                 lines)
                         name line))
                      '("x" "y")))
             (pieces 0))
        (while (seq-some #'thread-live-p threads)
          (let ((size (buffer-size)))
            (goto-char (point-min))
            (insert "-")
            (goto-char (point-max))
            (insert "+")
            (goto-char (point-min))
            (sleep-for 0.003)
            (when (> (buffer-size) (+ size 2))
              (setq pieces (1+ pieces)))))
        (mapc #'thread-join threads)
        (should (> pieces 2))
        (dolist (name '("x" "y"))
          (goto-char (point-min))
          (should (search-forward
                   (mapconcat (lambda (i) (format "%s%d%s\n" name i line))
                              (number-sequence 0 (1- lines)))
                   nil t)))))))

(ert-deftest call-process-thread-buffer-killed ()
  "Killing the output buffer ends the program and signals an error."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (not (eq system-type 'windows-nt))))
  (callproc-tests--with-file file
    (let* ((buffer (generate-new-buffer " *callproc*"))
           (thread (with-current-buffer buffer
                     (callproc-tests--start
                      "sh" nil t nil "-c"
                      "echo $$ > \"$0.pid\"; mv \"$0.pid\" \"$0\"
                       i=0; while test $i -lt 500; do
                         echo out; i=$((i + 1)); sleep 0.01
                       done"
                      file))))
      (while (not (file-exists-p file))
        (sleep-for 0.01))
      (kill-buffer buffer)
      (should-error (thread-join thread) :type 'thread-buffer-killed)
      (let ((pid (with-temp-buffer
                   (insert-file-contents file)
                   (read (current-buffer)))))
        (should-not (process-attributes pid))))))

(ert-deftest call-process-thread-buffer-killed-silently ()
  "Output for a killed buffer does not go to another buffer."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (not (eq system-type 'windows-nt))))
  (callproc-tests--with-file file
    (let* ((buffer (generate-new-buffer " *callproc*"))
           (thread (with-current-buffer buffer
                     (callproc-tests--start
                      "sh" nil t nil "-c"
                      (concat callproc-tests--await
                              "echo callproc-tests-output; exit 3")
                      file))))
      (thread-set-buffer-disposition thread 'silently)
      (kill-buffer buffer)
      (write-region "" nil file nil 'silent)
      (should (equal (thread-join thread) 3))
      (dolist (other (buffer-list))
        (with-current-buffer other
          (save-excursion
            (goto-char (point-min))
            (should-not (search-forward "callproc-tests-output" nil t))))))))

(ert-deftest call-process-thread-signal ()
  "A signal to a thread that waits for a program ends the program."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (not (eq system-type 'windows-nt))))
  (callproc-tests--with-file file
    (with-temp-buffer
      (let ((thread (callproc-tests--start
                     "sh" nil t nil "-c"
                     (concat "trap 'echo $$ > \"$0.pid\"; exit 1' INT; "
                             callproc-tests--await
                             "echo out
                              i=0; while test $i -lt 500; do
                                i=$((i + 1)); sleep 0.01
                              done")
                     file)))
        (thread-signal thread 'quit nil)
        (write-region "" nil file nil 'silent)
        (should (eq (condition-case nil
                        (thread-join thread)
                      (quit 'quit))
                    'quit))
        ;; It got SIGINT, and the thread waited until it had exited.
        (should (file-exists-p (concat file ".pid")))
        (should-not (process-attributes
                     (with-temp-buffer
                       (insert-file-contents (concat file ".pid"))
                       (read (current-buffer)))))))))

(ert-deftest call-process-thread-sigint-ignored ()
  "A program that ignores SIGINT and writes much does not block the thread."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (executable-find "yes")
                    (not (eq system-type 'windows-nt))))
  (with-temp-buffer
    (let ((thread (callproc-tests--start
                   "sh" nil t nil "-c" "trap '' INT; echo out; exec yes")))
      (thread-signal thread 'quit nil)
      (with-timeout (10)
        (while (thread-live-p thread) (sleep-for 0.01)))
      (should-not (thread-live-p thread)))))

(ert-deftest call-process-thread-change-hooks ()
  "The change hooks run in pairs when another thread deletes the output."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (not (eq system-type 'windows-nt))))
  (callproc-tests--with-file file
    (with-temp-buffer
      (let ((calls nil) thread)
        (add-hook 'before-change-functions
                  (lambda (&rest _) (push 'before calls)) nil t)
        (add-hook 'after-change-functions
                  (lambda (&rest _) (push 'after calls)) nil t)
        (setq thread
              (callproc-tests--start
               "sh" nil t nil "-c"
               (concat "i=0; while test $i -lt 2000; do
                          echo 1234567890; i=$((i + 1))
                        done; " callproc-tests--await "echo end")
               file))
        (with-timeout (5) (while (= (buffer-size) 0) (sleep-for 0.01)))
        (let ((inhibit-modification-hooks t))
          (erase-buffer))
        (write-region "" nil file nil 'silent)
        (should (equal (thread-join thread) 0))
        (should (string-suffix-p "end\n" (buffer-string)))
        (while calls
          (should (eq (pop calls) 'after))
          (should (eq (pop calls) 'before)))))))

(ert-deftest call-process-thread-unibyte ()
  "Changing the representation of the output buffer signals an error."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (not (eq system-type 'windows-nt))))
  (callproc-tests--with-file file
    (with-temp-buffer
      (let ((thread (callproc-tests--start
                     "sh" nil t nil "-c"
                     (concat callproc-tests--await "echo äöü") file)))
        (set-buffer-multibyte nil)
        (write-region "" nil file nil 'silent)
        (thread-last-error t)
        (thread-join thread)
        (should (eq (car (thread-last-error t)) 'error))
        (should (= (buffer-size) 0))))))

(ert-deftest call-process-thread-swap-text ()
  "Output does not split a character when another thread swaps the text."
  (skip-unless (and (featurep 'threads) (executable-find "sh")
                    (not (eq system-type 'windows-nt))))
  (callproc-tests--with-file file
    (with-temp-buffer
      (insert (make-string 3000 ?a))
      (goto-char 2000)
      (let ((thread (callproc-tests--start
                     "sh" nil t nil "-c"
                     (concat callproc-tests--await "echo out") file))
            (other (generate-new-buffer " *callproc*")))
        (unwind-protect
            (progn
              (with-current-buffer other
                (insert (make-string 5000 ?漢))
                (goto-char 10))
              (buffer-swap-text other)
              (write-region "" nil file nil 'silent)
              (should (equal (thread-join thread) 0))
              (should (equal (buffer-string)
                             (concat (make-string 9 ?漢) "out\n"
                                     (make-string 4991 ?漢)))))
          (kill-buffer other))))))

(ert-deftest call-process-in-change-function ()
  "A function in `after-change-functions' can call a program."
  (skip-unless (executable-find "echo"))
  (with-temp-buffer
    (let ((inner nil))
      (add-hook 'after-change-functions
                (lambda (&rest _)
                  (push (with-temp-buffer
                          (call-process "echo" nil t nil "inner")
                          (buffer-string))
                        inner))
                nil t)
      (should (eq (call-process "echo" nil t nil "outer") 0))
      (should (equal (buffer-string) "outer\n"))
      (should inner)
      (should (seq-every-p (lambda (text) (equal text "inner\n")) inner)))))

;;; callproc-tests.el ends here
