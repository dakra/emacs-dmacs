;;; alloc-tests.el --- alloc tests -*- lexical-binding: t -*-

;; Copyright (C) 2015-2026 Free Software Foundation, Inc.

;; Author: Daniel Colascione <dancol@dancol.org>
;; Keywords:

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

;;; Code:

(require 'ert)
(require 'ert-x)
(require 'cl-lib)

(ert-deftest finalizer-object-type ()
  (should (equal (type-of (make-finalizer #'ignore)) 'finalizer)))

(ert-deftest record-1 ()
  (let ((x (record 'foo 1 2 3)))
    (should (recordp x))
    (should (eq (type-of x) 'foo))
    (should (eq (aref x 0) 'foo))
    (should (eql (aref x 3) 3))
    (should (eql (length x) 4))))

(ert-deftest record-2 ()
  (let ((x (make-record 'bar 1 0)))
    (should (eql (length x) 2))
    (should (eql (aref x 1) 0))))

(ert-deftest record-3 ()
  (let* ((x (record 'foo 1 2 3))
         (y (copy-sequence x)))
    (should-not (eq x y))
    (dotimes (i 4)
      (should (eql (aref x i) (aref y i))))))

(ert-deftest alloc-tests-sigterm-during-gc ()
  "Signals during a garbage collection end Emacs after its hooks."
  (skip-when (eq system-type 'windows-nt))
  (dolist (options '(("-nw") ("--batch")))
    (ert-with-temp-file file
      (let* ((process-environment (cons "TERM=xterm" process-environment))
             (form `(let ((name (concat ,(file-name-directory file) "name")))
                      (add-hook 'kill-emacs-hook
                                (lambda ()
                                  (garbage-collect)
                                  (expand-file-name name)
                                  (sleep-for 0.2)
                                  (write-region "hook" nil ,file)))
                      (send-string-to-terminal "ready")
                      (while t (garbage-collect))))
             (process (make-process
                       :name "gc" :connection-type 'pty
                       :command `(,(expand-file-name invocation-name
                                                     invocation-directory)
                                  "-Q" ,@options
                                  "--eval" ,(prin1-to-string form))))
             (output ""))
        (set-process-filter process (lambda (_ string)
                                      (setq output (concat output string))))
        (with-timeout (30 (delete-process process) (ert-fail "Timeout"))
          (while (not (string-search "ready" output))
            (accept-process-output process 0.1))
          (sleep-for 0.1)
          (signal-process process 'SIGTERM)
          (signal-process process 'SIGHUP)
          (sleep-for 0.1)
          (signal-process process 'SIGHUP)
          (while (process-live-p process)
            (accept-process-output process 0.1)))
        (should (eq (process-status process) 'exit))
        (should (equal (with-temp-buffer (insert-file-contents file)
                                         (buffer-string))
                       "hook"))))))

;;; alloc-tests.el ends here
