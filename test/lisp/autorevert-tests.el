;;; autorevert-tests.el --- Tests of auto-revert   -*- lexical-binding: t -*-

;; Copyright (C) 2015-2027 Free Software Foundation, Inc.

;; Author: Michael Albinus <michael.albinus@gmx.de>

;; This file is part of GNU Emacs.
;;
;; GNU Emacs is free software: you can redistribute it and/or
;; modify it under the terms of the GNU General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.
;;
;; GNU Emacs is distributed in the hope that it will be useful, but
;; WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
;; General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with GNU Emacs.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Some of the tests require access to a remote host files.  Since
;; this could be problematic, a mock-up connection method "mock" is
;; used.  Emulating a remote connection, it simply calls "sh -i".
;; Tramp's file name handlers still run, so this test is sufficient
;; except for connection establishing.

;; If you want to test a real Tramp connection, set
;; $REMOTE_TEMPORARY_FILE_DIRECTORY to a suitable value in order to
;; overwrite the default value.  If you want to skip tests accessing a
;; remote host, set this environment variable to "/dev/null" or
;; whatever is appropriate on your system.

;; For the remote file-notify library, Tramp checks for the existence
;; of a respective command.  The first command found is used.  In
;; order to use a dedicated one, the environment variable
;; $REMOTE_FILE_NOTIFY_LIBRARY shall be set, possible values are
;; "inotifywait", "gio" and "smb-notify".

;; Local file-notify libraries are auto-detected during Emacs
;; configuration.  This can be changed with a respective configuration
;; argument, like
;;
;;   --with-file-notification=inotify
;;   --with-file-notification=kqueue
;;   --with-file-notification=gfile
;;   --with-file-notification=w32

;; A whole test run can be performed calling the command `auto-revert-test-all'.

;;; Code:

(require 'tramp)
(require 'ert-x)
(require 'autorevert)

(setq auth-source-cache-expiry nil
      auth-source-save-behavior nil
      auto-revert-debug nil
      auto-revert-notify-exclude-dir-regexp "nothing-to-be-excluded"
      auto-revert-stop-on-user-input nil
      ert-temp-file-suffix ""
      file-notify-debug nil
      password-cache-expiry nil
      remote-file-name-inhibit-cache nil
      tramp-allow-unsafe-temporary-files t
      tramp-cache-read-persistent-data t ;; For auth-sources.
      tramp-verbose 0
      ;; When the remote user id is 0, Tramp refuses unsafe temporary files.
      tramp-allow-unsafe-temporary-files
      (or tramp-allow-unsafe-temporary-files noninteractive))

(defvar auto-revert--test-rootdir temporary-file-directory)
(defvar auto-revert--test-monitors nil)

(defun auto-revert--timeout ()
  "Time to wait for a message."
  (+ auto-revert-interval 1))

(defvar auto-revert--messages nil
  "Used to collect messages issued during a section of a test.")

;; Filter suppressed remote file-notify libraries.
(when (stringp (getenv "REMOTE_FILE_NOTIFY_LIBRARY"))
  (dolist (lib '("inotifywait" "gio" "smb-notify"))
    (unless (string-equal (getenv "REMOTE_FILE_NOTIFY_LIBRARY") lib)
      (add-to-list 'tramp-connection-properties `(nil ,lib nil)))))

(defvar auto-revert--test-enabled-remote-checked nil
  "Cached result of `auto-revert--test-enabled-remote'.
If the function did run, the value is a cons cell, the `cdr'
being the result.")

(defun auto-revert--test-enabled-remote ()
  "Whether remote file access is enabled."
  (unless (consp auto-revert--test-enabled-remote-checked)
    (setq
     auto-revert--test-enabled-remote-checked
     (cons
      t (ignore-errors
	  (and
	   (file-remote-p ert-remote-temporary-file-directory)
	   (file-directory-p ert-remote-temporary-file-directory)
	   (file-writable-p ert-remote-temporary-file-directory))))))
  ;; Return result.
  (cdr auto-revert--test-enabled-remote-checked))

(defun auto-revert--wait-for-revert (buffer)
  "Wait until a message reports reversion of BUFFER.
This expects `auto-revert--messages' to be bound by
`ert-with-message-capture' before calling."
  ;; This is a central place to check for proper library and monitor.
  (auto-revert--skip-unless-proper-library-and-monitor buffer)
  (let ((text-quoting-style 'grave))
    (auto-revert-test--wait-for
     (lambda () (string-match-p
                 (rx bol "Reverting buffer `"
                     (literal (buffer-name buffer)) "'" eol)
                 (or auto-revert--messages "")))
     (auto-revert--timeout))))

(defun auto-revert--test-library ()
  "The used library for the test, as a string.
In the remote case, it is the process name which runs on the
remote host, or nil."
  (if (null (file-remote-p auto-revert--test-rootdir))
      (symbol-name file-notify--library)
    (and (processp auto-revert-notify-watch-descriptor)
	 (replace-regexp-in-string
	  "<[[:digit:]]+>\\'" ""
	  (process-name auto-revert-notify-watch-descriptor)))))

(defun auto-revert--test-monitor ()
  "The used monitor for the test, as a symbol.
This returns only for (local) gfilenotify, (remote) gio or (remote)
smb-notify libraries; otherwise it is nil.
`auto-revert-notify-watch-descriptor' must be a valid watch descriptor."
  ;; We cache the result, because after `file-notify-rm-watch',
  ;; `gfile-monitor-name' does not return a proper result anymore.
  ;; But we still need this information.  So far, we know the monitors
  ;; - GFamFileMonitor (gfilenotify on cygwin)
  ;; - GFamDirectoryMonitor (gfilenotify on Solaris)
  ;; - GInotifyFileMonitor (gfilenotify and gio on GNU/Linux)
  ;; - GKqueueFileMonitor (gfilenotify and gio on FreeBSD)
  ;; - GPollFileMonitor (gio on cygwin)
  ;; - SMBSamba (smb-notify on Samba server)
  ;; - SMBWindows (smb-notify on MS Windows).
  (when auto-revert-notify-watch-descriptor
    (or (alist-get
         auto-revert-notify-watch-descriptor auto-revert--test-monitors)
        (when (member
               (auto-revert--test-library) '("gfilenotify" "gio" "smb-notify"))
	  (add-to-list
	   'auto-revert--test-monitors
	   (cons auto-revert-notify-watch-descriptor
	         (if (file-remote-p auto-revert--test-rootdir)
                     ;; `auto-revert-notify-watch-descriptor' is the
                     ;; connection process.
                     (progn
                       (while (and (process-live-p
                                    auto-revert-notify-watch-descriptor)
                                   (not (tramp-connection-property-p
		                         auto-revert-notify-watch-descriptor
                                         "file-monitor")))
                         (accept-process-output
                          auto-revert-notify-watch-descriptor 0))
		       (tramp-get-connection-property
		        auto-revert-notify-watch-descriptor "file-monitor"))
		   (and (functionp 'gfile-monitor-name)
		        (gfile-monitor-name
                         auto-revert-notify-watch-descriptor)))))
          ;; If we don't know the monitor, there are good chances the
          ;; test will fail.  We skip it.
          (unless (alist-get
                   auto-revert-notify-watch-descriptor auto-revert--test-monitors)
            (ert-skip "Cannot determine test monitor")))
	(alist-get
         auto-revert-notify-watch-descriptor auto-revert--test-monitors))))

(defun auto-revert--skip-unless-proper-library-and-monitor (&optional buffer)
  "Skip unless there is no proper file notification library.
It is checked for buffer-local `auto-revert-notify-watch-descriptor'."
  (with-current-buffer (or buffer (current-buffer))
    (when (eq (auto-revert--test-monitor) 'GKqueueFileMonitor)
      (ert-skip (format "Monitor %s does not support auto-revert"
                        (auto-revert--test-monitor))))))

(defmacro auto-revert--deftest-remote (test docstring)
  "Define ert `TEST-remote' for remote files."
  (declare (indent 1) (debug (symbolp stringp)))
  `(ert-deftest ,(intern (concat (symbol-name test) "-remote")) ()
     ,docstring
     :tags '(:expensive-test)
     (let ((auto-revert--test-rootdir
	    ert-remote-temporary-file-directory)
           (auto-revert-remote-files t)
	   (ert-test (ert-get-test ',test))
           vc-handled-backends)
       (skip-unless (auto-revert--test-enabled-remote))
       (tramp-cleanup-connection
	(tramp-dissect-file-name auto-revert--test-rootdir) t 'keep-password)
       (condition-case err
           (funcall (ert-test-body ert-test))
         (error (message "%S" err) (signal err))))))

(defmacro with-auto-revert-test (&rest body)
  (declare (debug t))
  `(let ((auto-revert-interval-orig auto-revert-interval)
         (auto-revert--lockout-interval-orig auto-revert--lockout-interval)
         (ert-temp-file-prefix
          (expand-file-name "auto-revert-test" auto-revert--test-rootdir)))
     (unwind-protect
         (progn
           (unless (file-remote-p auto-revert--test-rootdir)
             (customize-set-variable 'auto-revert-interval 0.1)
             (setq auto-revert--lockout-interval 0.05))
           ,@body)
       (customize-set-variable 'auto-revert-interval auto-revert-interval-orig)
       (setq auto-revert--lockout-interval auto-revert--lockout-interval-orig)
       (ignore-errors (file-notify-rm-all-watches))
       (sleep-for 1))))

(defun auto-revert-test--write-region (string file &optional append)
  "Write STRING to FILE."
  (write-region string nil file append 'no-message))

(defun auto-revert-test--write-file (string file &optional append)
  "Write STRING to FILE.
Set modified file time in order to trigger auto-revert."
  (auto-revert-test--write-region string file append)
  (set-file-times file (time-subtract nil (seconds-to-time 60))))

(ert-deftest auto-revert-test00-auto-revert-mode ()
  "Check autorevert for a file."
  ;; `auto-revert-buffers' runs every 5".  And we must wait, until the
  ;; file has been reverted.
  (with-auto-revert-test
   (ert-with-temp-file tmpfile
     :prefix ert-temp-file-prefix
     (let (buf)
       (unwind-protect
           (progn
             (auto-revert-test--write-region "any text" tmpfile)
             (setq buf (find-file-noselect tmpfile))
             (with-current-buffer buf
               (ert-with-message-capture auto-revert--messages
                 (should
                  (string-equal
                   (substring-no-properties (buffer-string)) "any text"))
                 ;; `buffer-stale--default-function' checks for
                 ;; `verify-visited-file-modtime'.  We must ensure that it
                 ;; returns nil.  We also clean up.
                 (auto-revert-mode 1)
                 (should auto-revert-mode)
                 ;; There was already an initial call of
                 ;; `auto-revert-handler', which locks file
                 ;; notification.  Reset this lock.
                 (setq auto-revert--last-time 0)
                 (auto-revert-test--wait-for
                  (lambda () (null auto-revert--lockout-timer))
                  (auto-revert--timeout))

                 (auto-revert-test--write-file "another text" tmpfile)

                 ;; Check, that the buffer has been reverted.
                 (auto-revert--wait-for-revert buf))
               (should
                (string-match-p
                 "another text" (substring-no-properties (buffer-string))))

               ;; When the buffer is modified, it shall not be reverted.
               (ert-with-message-capture auto-revert--messages
                 (set-buffer-modified-p t)
                 (auto-revert-test--write-file "any text" tmpfile)

                 ;; Check, that the buffer hasn't been reverted.
                 (auto-revert--wait-for-revert buf))
               (should-not
                (string-match-p
                 "any text" (substring-no-properties (buffer-string))))))

         ;; Exit.
         (ignore-errors
           (with-current-buffer buf (set-buffer-modified-p nil))
           (kill-buffer buf)))))))

(auto-revert--deftest-remote auto-revert-test00-auto-revert-mode
  "Check autorevert for a remote file.")

;; This is inspired by Bug#21841.
(ert-deftest auto-revert-test01-auto-revert-several-files ()
  "Check autorevert for several files at once."
  (let ((default-directory auto-revert--test-rootdir))
    (skip-unless
     (executable-find "cp" (file-remote-p auto-revert--test-rootdir))))

  (with-auto-revert-test
   (ert-with-temp-directory tmpdir1
     :prefix (concat ert-temp-file-prefix "-parent")
     (ert-with-temp-directory tmpdir2
       :prefix (concat ert-temp-file-prefix "-parent")
       (ert-with-temp-file tmpfile1
         :prefix (expand-file-name "auto-revert-test" tmpdir1)
         (ert-with-temp-file tmpfile2
           :prefix (expand-file-name "auto-revert-test" tmpdir2)
           (let (buf1 buf2)
             (unwind-protect
                 (ert-with-message-capture auto-revert--messages
                   (auto-revert-test--write-region "any text" tmpfile1)
                   (setq buf1 (find-file-noselect tmpfile1))
                   (auto-revert-test--write-region "any text" tmpfile2)
                   (setq buf2 (find-file-noselect tmpfile2))

                   (dolist (buf (list buf1 buf2))
                     (with-current-buffer buf
                       (should
                        (string-equal
                         (substring-no-properties (buffer-string)) "any text"))
                       ;; `buffer-stale--default-function' checks for
                       ;; `verify-visited-file-modtime'.  We must ensure that
                       ;; it returns nil.
                       (auto-revert-mode 1)
                       (should auto-revert-mode)))

                   ;; Modify files.  We wait for a second, in order to have
                   ;; another timestamp.
                   ;; `tmpdir2' is not under auto-revert.
                   (auto-revert-test--write-file
                    "another text"
                    (expand-file-name (file-name-nondirectory tmpfile1) tmpdir2))
                   (auto-revert-test--write-file
                    "another text"
                    (expand-file-name (file-name-nondirectory tmpfile2) tmpdir2))

                   ;; (copy-directory tmpdir2 tmpdir1 'keep 'copy-contents)
                   ;; Strange, that `copy-directory' does not work as
                   ;; expected.  The following shell command is not
                   ;; portable on all platforms, unfortunately.
                   (let ((default-directory auto-revert--test-rootdir))
                     (shell-command
                      (format "%s -pf %s/* %s"
                              (executable-find "cp" t)
                              (file-local-name tmpdir2)
                              (file-local-name tmpdir1))))

                   ;; Check, that the buffers have been reverted.
                   (dolist (buf (list buf1 buf2))
                     (with-current-buffer buf
                       (auto-revert--wait-for-revert buf)
                       (should
                        (string-match-p
                         "another text"
                         (substring-no-properties (buffer-string)))))))

               ;; Exit.
               (ignore-errors
                 (dolist (buf (list buf1 buf2))
                   (with-current-buffer buf (set-buffer-modified-p nil))
                   (kill-buffer buf)))))))))))

(auto-revert--deftest-remote auto-revert-test01-auto-revert-several-files
  "Check autorevert for several remote files at once.")

;; This is inspired by Bug#23276.
(ert-deftest auto-revert-test02-auto-revert-deleted-file ()
  "Check autorevert for a deleted file."
  (with-auto-revert-test
   (ert-with-temp-file tmpfile
     :prefix ert-temp-file-prefix
     (let (buf)
       (unwind-protect
           (progn
             (auto-revert-test--write-region "any text" tmpfile)
             (setq buf (find-file-noselect tmpfile))
             (with-current-buffer buf
               (should-not
                (file-notify-valid-p auto-revert-notify-watch-descriptor))
               (should
                (string-equal
                 (substring-no-properties (buffer-string)) "any text"))
               ;; `buffer-stale--default-function' checks for
               ;; `verify-visited-file-modtime'.  We must ensure that
               ;; it returns nil.
               (auto-revert-mode 1)
               (should auto-revert-mode)

               ;; Remove file while reverting.  We simulate this by
               ;; modifying `before-revert-hook'.
               (add-hook
                'before-revert-hook
                (lambda ()
                  (when auto-revert-debug
                    (message "before-revert-hook %s deleted" buffer-file-name))
                  (delete-file buffer-file-name))
                nil t)

               (ert-with-message-capture auto-revert--messages
                 (auto-revert-test--write-file "another text" tmpfile)
                 (auto-revert--wait-for-revert buf))
               ;; Check, that the buffer hasn't been reverted.  File
               ;; notification should be disabled, falling back to
               ;; polling.
               (should
                (string-match-p
                 "any text" (substring-no-properties (buffer-string))))

               ;; Once the file has been recreated, the buffer shall be
               ;; reverted.
               (kill-local-variable 'before-revert-hook)
               (ert-with-message-capture auto-revert--messages
                 (auto-revert-test--write-file "another text" tmpfile)
                 (auto-revert--wait-for-revert buf))
               ;; Check, that the buffer has been reverted.
               (should
                (string-match-p
                 "another text" (substring-no-properties (buffer-string))))

               ;; An empty file shall still be reverted.
               (ert-with-message-capture auto-revert--messages
                 (auto-revert-test--write-file "" tmpfile)
                 (auto-revert--wait-for-revert buf))
               ;; Check, that the buffer has been reverted.
               (should
                (string-equal "" (substring-no-properties (buffer-string))))))

         ;; Exit.
         (ignore-errors
           (with-current-buffer buf (set-buffer-modified-p nil))
           (kill-buffer buf)))))))

(auto-revert--deftest-remote auto-revert-test02-auto-revert-deleted-file
  "Check autorevert for a deleted remote file.")

(ert-deftest auto-revert-test03-auto-revert-tail-mode ()
  "Check autorevert tail mode."
  (with-auto-revert-test
   ;; `auto-revert-buffers' runs every 5".  And we must wait, until the
   ;; file has been reverted.
   (ert-with-temp-file tmpfile
     :prefix ert-temp-file-prefix
     (let (buf)
       (unwind-protect
           (ert-with-message-capture auto-revert--messages
             (auto-revert-test--write-region "any text" tmpfile)
             (setq buf (find-file-noselect tmpfile))
             (with-current-buffer buf
               ;; `buffer-stale--default-function' checks for
               ;; `verify-visited-file-modtime'.  We must ensure that it
               ;; returns nil.
               (auto-revert-tail-mode 1)
               (should auto-revert-tail-mode)
               (erase-buffer)
               (insert "modified text\n")
               (set-buffer-modified-p nil)

               ;; Modify file.
               (auto-revert-test--write-file "another text" tmpfile 'append)

               ;; Check, that the buffer has been reverted.
               (auto-revert--wait-for-revert buf)
               (should
                (string-match-p
                 "modified text\nanother text"
                 (substring-no-properties (buffer-string))))))

         ;; Exit.
         (ignore-errors
           (with-current-buffer buf (set-buffer-modified-p nil))
           (kill-buffer buf)))))))

(auto-revert--deftest-remote auto-revert-test03-auto-revert-tail-mode
  "Check remote autorevert tail mode.")

(ert-deftest auto-revert-test04-auto-revert-mode-dired ()
  "Check autorevert for dired."
  ;; `auto-revert-buffers' runs every 5".  And we must wait, until the
  ;; file has been reverted.
  (with-auto-revert-test
   (ert-with-temp-directory tmpdir
     :prefix (concat ert-temp-file-prefix "-parent")
     (ert-with-temp-file tmpfile
       :prefix (expand-file-name "auto-revert-test" tmpdir)
       (let ((name (file-name-nondirectory tmpfile))
             buf)
         (unwind-protect
             (progn
               (setq buf (dired-noselect tmpdir))
               (with-current-buffer buf
                 ;; `buffer-stale--default-function' checks for
                 ;; `verify-visited-file-modtime'.  We must ensure that
                 ;; it returns nil.
                 (auto-revert-mode 1)
                 (should auto-revert-mode)
                 (should
                  (string-match-p
                   (rx bow (literal name) eow)
                   (substring-no-properties (buffer-string))))
                 ;; If we don't sleep for a while, this test fails on
                 ;; MS-Windows.
                 (if (eq system-type 'windows-nt)
                     (sleep-for 0.5))

                 ;; File stamps of remote files have an accuracy of 1
                 ;; second.  Wait a little bit.
                 (when (file-remote-p tmpfile)
                   (sleep-for (auto-revert--timeout)))
                 (ert-with-message-capture auto-revert--messages
                   ;; Delete file.
                   (delete-file tmpfile)
                   (auto-revert--wait-for-revert buf))
                 (if (eq system-type 'windows-nt)
                     (sleep-for 1))
                 ;; Check, that the buffer has been reverted.
                 (should-not
                  (string-match-p
                   (rx bow (literal name) eow)
                   (substring-no-properties (buffer-string))))

                 ;; File stamps of remote files have an accuracy of 1
                 ;; second.  Wait a little bit.
                 (when (file-remote-p tmpfile)
                   (sleep-for (auto-revert--timeout)))
                 (ert-with-message-capture auto-revert--messages
                   ;; Make dired buffer modified.  Check, that the
                   ;; buffer has been still reverted.
                   (set-buffer-modified-p t)
                   (auto-revert-test--write-region "any text" tmpfile)
                   (auto-revert--wait-for-revert buf))
                 ;; Check, that the buffer has been reverted.
                 (should
                  (string-match-p
                   (rx bow (literal name) eow)
                   (substring-no-properties (buffer-string))))))

           ;; Exit.
           (ignore-errors
             (with-current-buffer buf (set-buffer-modified-p nil))
             (kill-buffer buf))))))))

(auto-revert--deftest-remote auto-revert-test04-auto-revert-mode-dired
  "Check remote autorevert for dired.")

(defun auto-revert-test--buffer-string (buffer)
  "Contents of BUFFER as a string."
  (with-current-buffer buffer
    (substring-no-properties (buffer-string))))

(defun auto-revert-test--wait-for (pred max-wait)
  "Wait until PRED is true, or MAX-WAIT seconds elapsed."
  (let ((ct (current-time)))
    (while (and (< (float-time (time-subtract nil ct)) max-wait)
                (not (funcall pred)))
      (read-event nil nil 0.1))))

(defun auto-revert-test--wait-for-buffer-text (buffer string max-wait)
  "Wait until BUFFER has the contents STRING, or MAX-WAIT seconds elapsed."
  (auto-revert-test--wait-for
   (lambda () (string-equal (auto-revert-test--buffer-string buffer) string))
   max-wait))

(defun auto-revert-test--instrument-kill-buffer-hook (buffer)
  "Instrument local `kill-buffer-hook' with messages."
  (when auto-revert-debug
    (with-current-buffer buffer
      (add-hook
       'kill-buffer-hook
       (lambda ()
         (message
          "%S killed\n%s" (current-buffer) (with-output-to-string (backtrace))))
       nil 'local))))

(ert-deftest auto-revert-test05-global-notify ()
  "Test `global-auto-revert-mode'."
  (skip-unless (or file-notify--library
                   (file-remote-p auto-revert--test-rootdir)))

  (with-auto-revert-test
   (ert-with-temp-file file-1
     :prefix ert-temp-file-prefix
     (ert-with-temp-file file-2
       :prefix ert-temp-file-prefix
       (ert-with-temp-file file-3
         :prefix ert-temp-file-prefix
         (let ((auto-revert-use-notify t)
               (was-in-global-auto-revert-mode global-auto-revert-mode)
               (file-2b (concat file-2 "-b"))
               require-final-newline buf-1 buf-2 buf-3)
           (unwind-protect
               (progn
                 (setq buf-1 (find-file-noselect file-1))
                 (auto-revert-test--instrument-kill-buffer-hook buf-1)
		 (should-not (buffer-local-value 'auto-revert-mode buf-1))
		 (should-not (buffer-local-value 'auto-revert--global-mode buf-1))
                 (setq buf-2 (find-file-noselect file-2))
                 (auto-revert-test--instrument-kill-buffer-hook buf-2)
		 (should-not (buffer-local-value 'auto-revert-mode buf-2))
		 (should-not (buffer-local-value 'auto-revert--global-mode buf-2))
                 ;; File stamps of remote files have an accuracy of 1
                 ;; second.  Wait a little bit.
                 (when (file-remote-p file-1)
                   (sleep-for (auto-revert--timeout)))
                 (auto-revert-test--write-file "1-a" file-1)
                 (should
                  (string-equal (auto-revert-test--buffer-string buf-1) ""))

                 (global-auto-revert-mode 1) ; Turn it on.
                 (auto-revert--skip-unless-proper-library-and-monitor buf-1)
		 (should-not (buffer-local-value 'auto-revert-mode buf-1))
		 (should (buffer-local-value 'auto-revert--global-mode buf-1))
		 (should-not (buffer-local-value 'auto-revert-mode buf-2))
		 (should (buffer-local-value 'auto-revert--global-mode buf-2))

                 ;; buf-1 should have been reverted immediately when the mode
                 ;; was enabled.
                 (should
                  (string-equal (auto-revert-test--buffer-string buf-1) "1-a"))

                 ;; Alter a file.
                 (auto-revert-test--write-region "2-a" file-2)
                 (auto-revert-test--wait-for-buffer-text
                  buf-2 "2-a" (auto-revert--timeout))
                 (should
                  (string-equal (auto-revert-test--buffer-string buf-2) "2-a"))

                 ;; Visit a file, and modify it on disk.
                 (setq buf-3 (find-file-noselect file-3))
                 (auto-revert-test--instrument-kill-buffer-hook buf-3)
		 (should-not (buffer-local-value 'auto-revert-mode buf-3))
		 (should (buffer-local-value 'auto-revert--global-mode buf-3))
                 (auto-revert-test--write-region "3-a" file-3)
                 (auto-revert-test--wait-for-buffer-text
                  buf-3 "3-a" (auto-revert--timeout))
                 (should
                  (string-equal (auto-revert-test--buffer-string buf-3) "3-a"))

                 ;; Delete a visited file, and re-create it with new contents.
                 (delete-file file-1)
                 (should
                  (string-equal (auto-revert-test--buffer-string buf-1) "1-a"))
                 (auto-revert-test--write-region "1-b" file-1)
                 ;; Since the file is deleted, it needs at least
                 ;; `auto-revert-interval' to recognize the new file,
                 ;; while polling.  So increase the timeout.
                 (auto-revert-test--wait-for-buffer-text
                  buf-1 "1-b" (* 2 (auto-revert--timeout)))

                 ;; Write a buffer to a new file, then modify the new
                 ;; file on disk.
                 (with-current-buffer buf-2
                   (write-file file-2b))
                 (should
                  (string-equal (auto-revert-test--buffer-string buf-2) "2-a"))
                 (auto-revert-test--write-region "2-b" file-2b)
                 (auto-revert-test--wait-for-buffer-text
                  buf-2 "2-b" (auto-revert--timeout)))

             ;; Clean up.
             (unless was-in-global-auto-revert-mode
               (global-auto-revert-mode 0)) ; Turn it off.
             (dolist (buf (list buf-1 buf-2 buf-3))
               (ignore-errors
                 (with-current-buffer buf (setq-local kill-buffer-hook nil))
                 (kill-buffer buf)))
             (ignore-errors (delete-file file-2b)))))))))

(auto-revert--deftest-remote auto-revert-test05-global-notify
  "Test `global-auto-revert-mode' without polling for remote buffers.")

(ert-deftest auto-revert-test06-write-file ()
  "Verify that notification follows `write-file' correctly."
  (skip-unless (or file-notify--library
                   (file-remote-p auto-revert--test-rootdir)))

  (with-auto-revert-test
   (ert-with-temp-file file-1
     :prefix ert-temp-file-prefix
     (let ((auto-revert-use-notify t)
           (file-2 (concat file-1 "-2"))
           require-final-newline buf)
       (unwind-protect
           (progn
             (setq buf (find-file-noselect file-1))
             (with-current-buffer buf
               (insert "A")
               (save-buffer)

               (auto-revert-mode 1)
               (auto-revert--skip-unless-proper-library-and-monitor)

               (insert "B")
               (write-file file-2)

               ;; File stamps of remote files have an accuracy of 1
               ;; second.  Wait a little bit.
               (when (file-remote-p file-1)
                 (sleep-for (auto-revert--timeout)))
               (auto-revert-test--write-region "C" file-2)
               (auto-revert-test--wait-for-buffer-text
                buf "C" (auto-revert--timeout))
               (should
                (string-equal (substring-no-properties (buffer-string)) "C"))))

         ;; Clean up.
         (ignore-errors
           (with-current-buffer buf (set-buffer-modified-p nil))
           (kill-buffer buf))
         (ignore-errors (delete-file file-2)))))))

(auto-revert--deftest-remote auto-revert-test06-write-file
  "Test `write-file' in `auto-revert-mode' for remote buffers.")

;; This is inspired by Bug#44638, Bug#71424.
(ert-deftest auto-revert-test07-auto-revert-several-buffers ()
  "Check autorevert for several buffers visiting the same file."
  (skip-unless (or file-notify--library
                   (file-remote-p auto-revert--test-rootdir)))

  (with-auto-revert-test
   (ert-with-temp-file tmpfile
     :prefix ert-temp-file-prefix
     (let ((auto-revert-use-notify t)
           (num-buffers 10)
           require-final-newline buffers)

       (unwind-protect
           ;; Check indirect buffers.
           (ert-with-message-capture auto-revert--messages
             (auto-revert-test--write-region "any text" tmpfile)
             (push (find-file-noselect tmpfile) buffers)
             (with-current-buffer (car buffers)
               (should
                (string-equal
                 (substring-no-properties (buffer-string)) "any text"))
               ;; `buffer-stale--default-function' checks for
               ;; `verify-visited-file-modtime'.  We must ensure that
               ;; it returns nil.
               (auto-revert-mode 1)
               (should auto-revert-mode))

             (dolist (clone '(clone nil))
               (dotimes (i num-buffers)
                 (push (make-indirect-buffer
                        (car (last buffers))
                        (format "%s-%d-%s"
                                (buffer-file-name (car (last buffers))) i clone)
                        clone)
                       buffers)))
             (setq buffers (nreverse buffers))
             (dolist (buf buffers)
               (with-current-buffer buf
                 (should
                  (string-equal
                   (substring-no-properties (buffer-string)) "any text"))
                 (if (string-suffix-p "-nil" (buffer-name buf))
                     (should-not auto-revert-mode)
                   (should auto-revert-mode))))

             (auto-revert-test--write-file "another text" tmpfile)
             ;; Check, that the buffer has been reverted.
             (auto-revert--wait-for-revert (car buffers))
             (dolist (buf buffers)
               (with-current-buffer buf
                 (should
                  (string-equal
                   (substring-no-properties (buffer-string)) "another text"))))

             ;; Disabling autorevert in an indirect buffer does not
             ;; disable autorevert in the corresponding base buffer.
             (dolist (buf (cdr buffers))
               (with-current-buffer buf
                 (auto-revert-mode 0)
                 (should-not auto-revert-mode))
               (with-current-buffer (car buffers)
                 (should auto-revert-mode)))

             ;; Killing an indirect buffer does not disable autorevert in
             ;; the corresponding base buffer.
             (dolist (buf (cdr buffers))
               (kill-buffer buf))
             (with-current-buffer (car buffers)
               (should auto-revert-mode)))

         ;; Exit.
         (ignore-errors
           (dolist (buf buffers)
             (with-current-buffer buf (set-buffer-modified-p nil))
             (kill-buffer buf)))
         (setq buffers nil)
         (ignore-errors (delete-file tmpfile)))

       ;; Check direct buffers.
       (unwind-protect
           (ert-with-message-capture auto-revert--messages
             (auto-revert-test--write-region "any text" tmpfile)

             (dotimes (i num-buffers)
               (push (generate-new-buffer
                      (format "%s-%d" (file-name-nondirectory tmpfile) i))
                     buffers))
             (setq buffers (nreverse buffers))
             (dolist (buf buffers)
               (with-current-buffer buf
                 (insert-file-contents tmpfile 'visit)
                 (should
                  (string-equal
                   (substring-no-properties (buffer-string)) "any text"))
                 (auto-revert-mode 1)
                 (should auto-revert-mode)))

             (auto-revert-test--write-file "another text" tmpfile)
             ;; Check, that the buffers have been reverted.
             (dolist (buf buffers)
               (auto-revert--wait-for-revert buf)
               (with-current-buffer buf
                 (should
                  (string-equal
                   (substring-no-properties (buffer-string)) "another text")))))

         ;; Exit.
         (ignore-errors
           (dolist (buf buffers)
             (with-current-buffer buf (set-buffer-modified-p nil))
             (kill-buffer buf))))))))

(auto-revert--deftest-remote auto-revert-test07-auto-revert-several-buffers
  "Check autorevert for several buffers visiting the same remote file.")

(ert-deftest auto-revert-test08-auto-revert-inhibit-auto-revert ()
  "Check the power of `inhibit-auto-revert'."
  ;; `auto-revert-buffers' runs every 5".  And we must wait, until the
  ;; file has been reverted.
  (with-auto-revert-test
   (ert-with-temp-file tmpfile
     :prefix ert-temp-file-prefix
     (let (buf)
       (unwind-protect
           (progn
             (auto-revert-test--write-region "any text" tmpfile)
             (setq buf (find-file-noselect tmpfile))
             (with-current-buffer buf
               (ert-with-message-capture auto-revert--messages
                 (inhibit-auto-revert
                   (auto-revert-mode 1)
                   (should auto-revert-mode)

                   (auto-revert-test--write-file "another text" tmpfile)
                   ;; Check, that the buffer hasn't been reverted.
                   (auto-revert--wait-for-revert buf)
                   (should-not
                    (string-match-p
                     "another text" (substring-no-properties (buffer-string)))))

                 ;; Check, that the buffer has been reverted.
                 (auto-revert--wait-for-revert buf)
                 (should
                  (string-match-p
                   "another text" (substring-no-properties (buffer-string)))))))

         ;; Exit.
         (ignore-errors
           (with-current-buffer buf (set-buffer-modified-p nil))
           (kill-buffer buf)))))))

(auto-revert--deftest-remote auto-revert-test08-auto-revert-inhibit-auto-revert
  "Check the power of `inhibit-auto-revert' on a remote file.")

;; The VC state is computed in a thread.  These tests call
;; `auto-revert-handler' themselves, so that they do not depend on file
;; notifications.

(defmacro auto-revert-test--with-git (&rest body)
  "Evaluate BODY in a new Git repository, and kill the buffers of its files.
The files \"a\" to \"d\" are committed in it."
  (declare (indent 0) (debug t))
  `(ert-with-temp-directory dir
     (let ((default-directory (file-name-as-directory (file-truename dir)))
           (process-environment
            (append '("GIT_AUTHOR_NAME=A" "GIT_AUTHOR_EMAIL=a@example.com"
                      "GIT_COMMITTER_NAME=C" "GIT_COMMITTER_EMAIL=c@example.com")
                    process-environment)))
       (auto-revert-test--git "init" "-q")
       (dolist (file '("a" "b" "c" "d"))
         (write-region "old\n" nil file nil 'silent))
       (auto-revert-test--git "add" ".")
       (auto-revert-test--git "commit" "-qm" "First")
       (unwind-protect
           (progn ,@body)
         (auto-revert-test--wait-for-vc)
         (dolist (buffer (buffer-list))
           (when (string-prefix-p default-directory
                                  (or (buffer-file-name buffer) ""))
             (with-current-buffer buffer (set-buffer-modified-p nil))
             (kill-buffer buffer)))))))

(defun auto-revert-test--git (&rest args)
  "Run Git with ARGS and return its exit status."
  (apply #'call-process "git" nil nil nil args))

(defun auto-revert-test--vc-revert (file text)
  "Write TEXT to FILE behind the back of Emacs and revert its buffer.
Return the buffer."
  (with-current-buffer (find-file-noselect file)
    (setq-local auto-revert-mode t)
    (write-region text nil file nil 'silent)
    (set-file-times file (time-add (visited-file-modtime) 2))
    (auto-revert-handler)
    (should (equal (buffer-string) text))
    (current-buffer)))

(defun auto-revert-test--wait-for-vc ()
  "Wait until no VC state is computed in the background."
  (with-timeout (20 (ert-fail "The VC state did not arrive"))
    (while auto-revert--vc-queue
      (sleep-for 0.01))))

(defun auto-revert-test--vc-info (buffer)
  "Return what is known about the VC state of BUFFER, without asking Git."
  (with-current-buffer buffer
    (cons vc-mode
          (mapcar (lambda (property)
                    (vc-file-getprop buffer-file-name property))
                  '(vc-backend vc-state vc-working-revision
                               vc-git-symbolic-ref)))))

(defun auto-revert-test--vc-check (buffer)
  "Check that the VC state of BUFFER is what `vc-refresh-state' finds.
Return the state."
  (let ((info (auto-revert-test--vc-info buffer)))
    (with-current-buffer buffer (vc-refresh-state))
    (should (equal-including-properties
             info (auto-revert-test--vc-info buffer)))
    (nth 2 info)))

(ert-deftest auto-revert-test09-vc-states ()
  "Check the VC state of reverted files."
  (skip-unless (and (fboundp 'make-thread) (executable-find "git")))
  (auto-revert-test--with-git
    (write-region "ignored\n" nil ".gitignore" nil 'silent)
    ;; Two branches that both change "d".
    (auto-revert-test--git "checkout" "-qb" "other")
    (write-region "theirs\n" nil "d" nil 'silent)
    (auto-revert-test--git "commit" "-qam" "Theirs")
    (auto-revert-test--git "checkout" "-q" "-")
    (write-region "ours\n" nil "d" nil 'silent)
    (auto-revert-test--git "commit" "-qam" "Ours")
    (auto-revert-test--git "merge" "-q" "other")
    (let ((conflict (with-temp-buffer
                      (insert-file-contents "d")
                      (buffer-string)))
          buffers)
      (write-region "new\n" nil "added" nil 'silent)
      (auto-revert-test--git "add" "added")
      (auto-revert-test--git "rm" "-q" "--cached" "b")
      (write-region "edited\n" nil "c" nil 'silent)
      (find-file-noselect "c")
      (find-file-noselect "added")
      (dolist (file `(("a" . "edited\n") ("b" . "untracked\n") ("c" . "old\n")
                      ("d" . ,(concat conflict "more\n")) ("added" . "new\n")
                      ("ignored" . "x\n") ("unregistered" . "x\n")))
        (unless (file-exists-p (car file))
          (write-region "" nil (car file) nil 'silent))
        (push (auto-revert-test--vc-revert (car file) (cdr file)) buffers))
      (should (= (length auto-revert--vc-queue) 7))
      (auto-revert-test--wait-for-vc)
      (should (buffer-local-value 'smerge-mode (get-file-buffer "d")))
      (should (equal (mapcar #'auto-revert-test--vc-check (nreverse buffers))
                     '(edited unregistered up-to-date conflict added nil nil))))))

(ert-deftest auto-revert-test10-vc-state-meanwhile ()
  "Check what Lisp code sees before the VC state is known."
  (skip-unless (and (fboundp 'make-thread) (executable-find "git")))
  (auto-revert-test--with-git
    (let* ((buffer (find-file-noselect "a"))
           (mode (buffer-local-value 'vc-mode buffer)))
      (should (string-match "Git-" mode))
      (auto-revert-test--vc-revert "a" "new\n")
      (should (equal (buffer-local-value 'vc-mode buffer) mode))
      (should (eq (vc-state (expand-file-name "a")) 'edited))
      (auto-revert-test--wait-for-vc)
      (should (eq (auto-revert-test--vc-check buffer) 'edited))
      ;; A state that was found later wins.
      (auto-revert-test--vc-revert "a" "newer\n")
      (auto-revert-test--git "add" "a")
      (auto-revert-test--git "commit" "-qm" "Second")
      (vc-state-refresh (expand-file-name "a") 'Git)
      (auto-revert-test--wait-for-vc)
      (should (eq (vc-file-getprop "a" 'vc-state) 'up-to-date))
      ;; So does the lack of a back end.
      (auto-revert-test--vc-revert "a" "newest\n")
      (thread-join auto-revert--vc-thread)
      (auto-revert-test--git "rm" "-q" "--cached" "a")
      (auto-revert-test--git "commit" "-qm" "Third")
      (should-not (vc-backend (expand-file-name "a")))
      (auto-revert-test--wait-for-vc)
      (should-not (auto-revert-test--vc-check buffer))
      (should-not (buffer-local-value 'vc-mode buffer)))))

(ert-deftest auto-revert-test11-vc-buffer-changes ()
  "Check buffers that change while their VC state is computed."
  (skip-unless (and (fboundp 'make-thread) (executable-find "git")))
  (auto-revert-test--with-git
    (let ((a (auto-revert-test--vc-revert "a" "new\n"))
          (d (auto-revert-test--vc-revert "d" "new\n"))
          (c (auto-revert-test--vc-revert "c" "new\n"))
          (b (auto-revert-test--vc-revert "b" "new\n")))
      ;; This is also the buffer in which the thread was made.
      (kill-buffer a)
      (auto-revert-test--vc-revert "b" "old\n")
      (with-current-buffer c
        (set-visited-file-name "e" t))
      (with-current-buffer d
        (insert "typed"))
      (should (equal (mapcar #'car auto-revert--vc-queue) (list a d c b)))
      (auto-revert-test--wait-for-vc)
      (should-not (get-file-buffer "a"))
      (should (eq (auto-revert-test--vc-check b) 'up-to-date))
      (should-not (buffer-local-value 'vc-mode c))
      (should (eq (auto-revert-test--vc-check d) 'edited))
      (should (buffer-modified-p d))
      (should (equal (with-current-buffer d (buffer-string))
                     "typednew\n")))))

(ert-deftest auto-revert-test12-vc-errors ()
  "Check that an error or the end of the thread does not lose a VC state."
  (skip-unless (and (fboundp 'make-thread) (executable-find "git")))
  (auto-revert-test--with-git
    (let* ((state (symbol-function 'vc-git-state))
           (failed 0)
           (files '("a" "b" "c" "d"))
           (revert (lambda (text)
                     (mapcar (lambda (file)
                               (auto-revert-test--vc-revert file text))
                             files))))
      (cl-letf (((symbol-function 'vc-git-state)
                 (lambda (file)
                   (when (and (string-suffix-p "b" file)
                              (not (eq (current-thread) main-thread)))
                     (incf failed)
                     (error "No state for %s" file))
                   (funcall state file))))
        (let ((buffers (funcall revert "new\n")))
          (auto-revert-test--wait-for-vc)
          (should (= failed 1))
          (should (equal (mapcar #'auto-revert-test--vc-check buffers)
                         '(edited edited edited edited)))))
      (let ((buffers (funcall revert "old\n")))
        (sleep-for 0.001)
        (thread-signal auto-revert--vc-thread 'quit nil)
        (auto-revert-test--wait-for-vc)
        (should (equal (mapcar #'auto-revert-test--vc-check buffers)
                       '(up-to-date up-to-date up-to-date up-to-date)))))))

(ert-deftest auto-revert-test13-vc-kill-buffer ()
  "Check that killing a buffer while Git runs for it affects no other file."
  (skip-unless (and (fboundp 'make-thread) (executable-find "git")))
  (auto-revert-test--with-git
    (let ((one default-directory)
          (call (symbol-function 'vc-git--call))
          victim calls)
      (auto-revert-test--with-git
        (auto-revert-test--git "checkout" "-qb" "two")
        (auto-revert-test--git "commit" "-q" "--allow-empty" "-m" "Second")
        (cl-letf (((symbol-function 'vc-git--call)
                   (lambda (&rest args)
                     (when (and (buffer-live-p victim)
                                (not (eq (current-thread) main-thread))
                                (zerop (decf calls)))
                       ;; Run programs until the main thread has killed it.
                       (cl-loop repeat 500 while (buffer-live-p victim)
                                do (call-process "sleep" nil nil nil "0.01")))
                     (apply call args))))
          ;; Four programs run for each file.
          (dolist (call '(1 2 3 4))
            (setq calls call
                  victim (find-file-noselect (expand-file-name "a" one)))
            (let* ((text (format "%s\n" call))
                   (a (auto-revert-test--vc-revert
                       (expand-file-name "a" one) text))
                   (b (auto-revert-test--vc-revert "b" text))
                   (c (auto-revert-test--vc-revert
                       (expand-file-name "c" one) text))
                   (d (auto-revert-test--vc-revert "d" "old\n")))
              (should (eq a victim))
              (with-timeout (5) (while (> calls 0) (sleep-for 0.001)))
              (should (= calls 0))
              (should (eq (caar auto-revert--vc-queue) a))
              (kill-buffer a)
              (auto-revert-test--wait-for-vc)
              (should (equal (mapcar #'auto-revert-test--vc-check
                                     (list b c d))
                             '(edited edited up-to-date)))
              (should (string-suffix-p
                       "two" (buffer-local-value 'vc-mode b)))
              (should-not (string-suffix-p
                           "two" (buffer-local-value 'vc-mode c))))))))))

(ert-deftest auto-revert-test14-vc-symlink ()
  "Check that the VC state of a symbolic link does not use the thread."
  (skip-unless (and (fboundp 'make-thread) (executable-find "git")))
  (auto-revert-test--with-git
    (ert-with-temp-directory other
      (let ((link (expand-file-name "link" (file-truename other)))
            (file (expand-file-name "a"))
            (vc-follow-symlinks nil))
        (make-symbolic-link file link)
        (with-current-buffer (find-file-noselect link)
          (setq-local auto-revert-mode t)
          (write-region "new\n" nil file nil 'silent)
          (set-file-times file (time-add (visited-file-modtime) 2))
          (auto-revert-handler)
          (should (equal (buffer-string) "new\n"))
          (should-not auto-revert--vc-queue)
          (kill-buffer))))))

;; Mark all tests as unstable on Cygwin (bug#49665).
(when (eq system-type 'cygwin)
  (dolist (test (apropos-internal "^auto-revert" #'ert-test-boundp))
    (setf (ert-test-tags (ert-get-test test))
	  (cons :unstable (ert-test-tags (ert-get-test test))))))

(defun auto-revert-test-all (&optional interactive)
  "Run all tests for \\[auto-revert]."
  (interactive "p")
  (if interactive
      (ert-run-tests-interactively "^auto-revert-")
    (ert-run-tests-batch "^auto-revert-")))

(provide 'autorevert-tests)
;;; autorevert-tests.el ends here
