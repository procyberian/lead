;; support.scm -- Various support facilities, used by herd and lead.
;; Copyright (C) 2014 A.Sassmannshausen <alex.sassmannshausen@gmail.com>
;; Copyright (C) 2013-2014, 2016, 2018, 2020, 2022-2026 Ludovic Courtès <ludo@gnu.org>
;; Copyright (C) 2002, 2003 Wolfgang Jährling <wolfgang@pro-linux.de>
;; Copyright (C) 2016 Mathieu Lirzin <mthl@gnu.org>
;; Copyright (C) 2018 Danny Milosavljevic <dannym@scratchpost.org>
;; Copyright (C) 2025 David Thompson <dave@spritely.institute>
;;
;; This file is part of the PSD Lead.
;;
;; The PSD Lead is free software; you can redistribute it and/or modify it
;; under the terms of the GNU General Public License as published by
;; the Free Software Foundation; either version 3 of the License, or (at
;; your option) any later version.
;;
;; The PSD Lead is distributed in the hope that it will be useful, but
;; WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with the PSD Lead.  If not, see <https://www.gnu.org/licenses/>.

(define-module (lead support)
  #:use-module (lead config)
  #:autoload   (lead colors) (color-output? color colorize-string)
  #:use-module (fibers channels)
  #:use-module (fibers operations)
  #:use-module (fibers timers)
  #:use-module (ice-9 match)
  #:use-module (ice-9 format)
  #:autoload   (srfi srfi-1) (take fold-right)
  #:use-module (srfi srfi-9)
  #:use-module (srfi srfi-35)
  #:replace ((define/current-binding . define)
             (define/current-binding . define*))
  #:export (exception-with-kind-and-args?
            assert

            formatted-message
            formatted-message?
            formatted-message-string
            formatted-message-arguments

            (latent-value? . latent?)
            latent
            actual

            check-argument-types
            list-predicate
            list-of-symbols?
            list-of-strings?
            positive-integer?
            latent-predicate
            list-of-strings/latent?
            optional-string?
            optional-integer?

            alist-let*
            let-loop

            get-message*

            ring-buffer
            ring-buffer?
            ring-buffer-limit
            ring-buffer-empty?
            ring-buffer-head
            ring-buffer-insert
            ring-buffer->list
            list->ring-buffer
            at-most

            buffering
            catch-system-error
            with-system-error-handling
            with-atomic-file-output
            mkdir-p
            with-directory-excursion
            socket-address->string

            initialize-cli

            %gettext-domain
            with-delayed-translation
            l10n
            local-output
            display-version
            program-name
            report-error
            report-warning
            report-hint
            display-line
            non-blocking-port
            blocking-port

            user-homedir
            user-default-log-file
            system-default-log-file
            default-logfile-date-format
            default-config-file
            default-socket-dir
            default-socket-file
            current-socket-file
            %system-socket-file

            primitive-load*
            load-in-user-module
            eval-in-user-module

            %user-state-dir
            %user-log-dir
            %user-config-dir
            %user-cache-dir
            %user-runtime-dir

            verify-dir
            current-socket-directory-secure?)
  #:replace (make-hook
             hook?
             add-hook!
             run-hook))


;;;
;;; Hooks.
;;;

;; Below is a subset of Guile's hook interface that the Lead uses.  It is
;; necessary because as of Guile 3.0.11, hooks in Guile are implemented in C
;; and thus form a continuation barrier.

(define-record-type <hook>
  (%make-hook arity procs)
  hook?
  (arity hook-arity)
  (procs hook-procs set-hook-procs!))

(define* (make-hook #:optional (arity 0))
  (unless (and (exact-integer? arity) (>= arity 0))
    (error "arity must be a non-negative exact integer" arity))
  (%make-hook arity '()))

(define* (add-hook! hook proc #:optional append?)
  (match hook
    (($ <hook> _ procs)
     (set-hook-procs! hook (if append?
                               (append procs (list proc))
                               (cons proc procs))))))

(define (run-hook hook . args)
  (match hook
    (($ <hook> arity procs)
     (unless (= (length args) arity)
       (error (format #f "hook requires ~a arguments, got ~a"
                      arity (length args))
              hook))
     (for-each (lambda (proc) (apply proc args)) procs))))


(define exception-with-kind-and-args?
  ;; This procedure is missing as of Guile 3.0.11.
  (exception-predicate &exception-with-kind-and-args))

;; Like '&message', but as a format string with arguments.
(define-condition-type &formatted-message &error
  formatted-message?
  (format    formatted-message-string)
  (arguments formatted-message-arguments))

(define-syntax formatted-message
  (lambda (s)
    "Return a '&formatted-message' error condition."
    (syntax-case s (l10n)
      ((_ (l10n_ str) args ...)
       (string? (syntax->datum #'str))
       #'(condition
          (&formatted-message (format str)
                              (arguments (list args ...))))))))

(define-syntax-parameter current-binding
  ;; Binding currently being defined.
  (identifier-syntax #f))

(define-syntax define/current-binding
  (syntax-rules ()
    "Like 'define' and 'define*', but set 'current-binding' to the binding
being defined, as a symbol."
    ((_ (name . parameters) body ...)
     (define/current-binding name
       (lambda* parameters
         body ...)))
    ((_ name exp)
     (define name
       (syntax-parameterize ((current-binding (identifier-syntax 'name)))
         exp)))))

(define-syntax assert
  (lambda (s)
    "Assert that expression @var{exp} does not evaluate to @code{#f}."
    (syntax-case s ()
      ((_ exp)
       (let ((location (and=> (syntax-source #'exp)
                              (lambda (properties)
                                (let ((file (assq-ref properties 'filename))
                                      (line (assq-ref properties 'line)))
                                  (if (and file line)
                                      (string-append file ":"
                                                     (number->string line))
                                      "<unknown-location>"))))))
         #`(unless exp
             (if current-binding
                 (local-output (l10n "~a: Assertion ~s failed in procedure '~a'.")
                               #,location 'exp current-binding)
                 (local-output (l10n "~a: Assertion ~s failed.")
                               #,location 'exp))
             (throw 'assertion-failed)))))))

(define-syntax alist-let*
  (syntax-rules ()
    "Bind the given KEYs in EXP to the corresponding items in ALIST.  ALIST
is assumed to be a list of two-element tuples rather than a traditional list
of pairs."
    ((_ alist (key ...) exp ...)
     (let ((key (and=> (assoc-ref alist 'key) car)) ...)
       exp ...))))

(define-syntax-rule (let-loop loop ((variable value) ...)
                              body ...)
  "Similar to a named let, define @var{loop} as a procedure that takes the given
@var{variable}s and their initial @var{value}s.  The main difference is that
@var{loop} is in fact a macro that can be passed a subset of @var{variable}s.
The example below illustrates that:

@example
(let-loop loop ((x 1) (y 2) (z 3))
  (match (get-message channel)
    ('print-x
     (display x)
     (loop))                ;x, y, and z unchanged
    (('set-y value)
     (loop (y value)))))    ;only y gets a new value
@end example

That reduces the amount of boilerplate for loops with many variables."
  (let real-loop ((variable value) ...)
    (define-syntax extract-value
      (syntax-rules (variable ...)
        ;; Extract the value of the variable given as its first argument among
        ;; the given arguments.
        ((_ variable ((variable x) rest (... ...)))
         x)
        ...
        ((_ binding ((_ _) rest (... ...)))
         (extract-value binding (rest (... ...))))
        ((_ binding ())
         binding)))
    (letrec-syntax ((loop (syntax-rules (variable ...)
                            ((_ args (... ...))
                             (real-loop
                              (extract-value variable (args (... ...)))
                              ...)))))
      body ...)))


;;;
;;; Fibers utilities.
;;;

(define* (get-message* channel timeout
                       #:optional default)
  "Receive a message from @var{channel} and return it, or, if the message hasn't
arrived before @var{timeout} seconds, return @var{default}."
  (perform-operation
   (choice-operation (get-operation channel)
                     (wrap-operation (sleep-operation timeout)
                                     (const default)))))


;;; Ring Buffer Type

;; The poor developer's persistent "ring buffer": it holds between N and 2N
;; elements, but has O(1) insertion.
(define-record-type <ring-buffer>
  (%ring-buffer limit front-length front rear)
  ring-buffer?
  (limit         ring-buffer-limit)
  (front-length  ring-buffer-front-length)
  (front         ring-buffer-front)
  (rear          ring-buffer-rear))

(define (ring-buffer size)
  "Return an ring buffer that can hold @var{size} elements."
  (%ring-buffer size 0 '() '()))

(define-inlinable (ring-buffer-empty? buffer)
  "Return true if @var{buffer} is empty."
  (match buffer
    (($ <ring-buffer> limit front-length front rear)
     (and (null? front) (null? rear)))))

(define-inlinable (ring-buffer-head buffer)
  "Return the most-recently inserted element from @var{buffer}.  An error is
raised if @var{buffer} is empty."
  (match buffer
    (($ <ring-buffer> limit front-length (head . _) rear)
     head)))

(define-inlinable (ring-buffer-insert element buffer)
  "Insert @var{element} to the front of @var{buffer}.  If @var{buffer} is
already full, its oldest element is removed."
  (match buffer
    (($ <ring-buffer> limit front-length front rear)
     (if (< front-length limit)
         (let ((front-length (+ 1 front-length)))
           (%ring-buffer limit front-length
                         (cons element front)
                         (if (= limit front-length)
                             '()
                             rear)))
         (%ring-buffer limit 1
                       (list element) front)))))

(define (ring-buffer->list buffer)
  "Convert @var{buffer} into a list."
  (match buffer
    (($ <ring-buffer> limit front-length front rear)
     (if (= limit front-length)
         front
         (append front (at-most (- limit front-length) rear))))))

(define (list->ring-buffer lst size)
  "Return a ring buffer with capacity @var{size} containing @var{lst}.  The
first @var{size} elements of @var{lst} actually make it it in the ring buffer."
  (fold-right ring-buffer-insert
              (ring-buffer size)
              lst))

(define (at-most max-length lst)
  "If @var{lst} is shorter than @var{max-length}, return it and the empty list;
otherwise return its @var{max-length} first elements and its tail."
  (let loop ((len 0)
             (lst lst)
             (result '()))
    (match lst
      (()
       (values (reverse result) '()))
      ((head . tail)
       (if (>= len max-length)
           (values (reverse result) lst)
           (loop (+ 1 len) tail (cons head result)))))))

(define (buffering port type . args)
  "Return PORT after changing its buffering to TYPE and ARGS."
  (apply setvbuf port type args)
  port)

;; Evaluate `EXPR ...' until a system error occurs, then skip the
;; remaining code.
(define-syntax-rule (catch-system-error EXPR ...)
  (catch 'system-error
    (lambda ()
      EXPR ...)
    (lambda (key . args)
      #f)))

(define (with-atomic-file-output file proc)       ;copied from Guix
  "Call PROC with an output port for the file that is going to replace FILE.
Upon success, FILE is atomically replaced by what has been written to the
output port, and PROC's result is returned."
  (let* ((template (string-append file ".XXXXXX"))
         (out      (mkstemp! template)))
    (with-throw-handler #t
      (lambda ()
        (let ((result (proc out)))
          (close out)
          (rename-file template file)
          result))
      (lambda (key . args)
        (catch-system-error (delete-file template))))))

(define* (mkdir-p dir #:optional mode)  ;copied from Guix
  "Create directory DIR and all its ancestors.  Ensure DIR itself has the
given MODE."
  (define absolute?
    (string-prefix? "/" dir))

  (define not-slash
    (char-set-complement (char-set #\/)))

  (let loop ((components (string-tokenize dir not-slash))
             (root       (if absolute?
                             ""
                             ".")))
    (match components
      ((head tail ...)
       (let ((path (string-append root "/" head)))
         (catch 'system-error
           (lambda ()
             (if mode
                 (mkdir path mode)
                 (mkdir path))
             (loop tail path))
           (lambda args
             ;; On GNU/Hurd we can get EROFS instead of EEXIST here.  Thus, if
             ;; we get something other than EEXIST, check whether PATH exists.
             ;; See <https://lists.gnu.org/archive/html/guix-devel/2016-02/msg00049.html>.
             (if (or (= EEXIST (system-error-errno args))
                     (let ((st (stat path #f)))
                       (and st (eq? 'directory (stat:type st)))))
                 (loop tail path)
                 (apply throw args))))))
      (()
       (when mode
         (chmod dir mode))))))

(define-syntax-rule (with-directory-excursion dir body ...) ;copied from Guix
  "Run BODY with DIR as the process's current directory."
  (let ((init (getcwd)))
   (dynamic-wind
     (lambda ()
       (chdir dir))
     (lambda ()
       body ...)
     (lambda ()
       (chdir init)))))

(define (socket-address->string address)
  "Return a human-readable representation of ADDRESS, an object as returned by
'make-socket-address'."
  (let ((family (sockaddr:fam address)))
    (cond ((= AF_INET family)
           (string-append (inet-ntop AF_INET (sockaddr:addr address))
                          ":" (number->string (sockaddr:port address))))
          ((= AF_INET6 family)
           (string-append "[" (inet-ntop AF_INET6 (sockaddr:addr address)) "]"
                          ":" (number->string (sockaddr:port address))))
          ((= AF_UNIX family)
           (sockaddr:path address))
          (else
           (object->string address)))))


;;;
;;; Latent values.
;;;

;; Latent values are like promises but without memoization, or like thunks but
;; with a disjoint data type.
(define-record-type <latent-value>
  (latent-value thunk)
  latent-value?
  (thunk latent-value-thunk))

(define-syntax-rule (latent exp)
  "Create a latent value from @var{exp}.  Call @code{actual} to get the actual
value of a latent value."
  (latent-value (lambda () exp)))

(define (actual obj)
  "If @var{obj} is a latent value, evaluate it and return the result;
otherwise return @var{obj}."
  (if (latent-value? obj)
      ((latent-value-thunk obj))
      obj))



(define %gettext-domain
  ;; The gettext message domain.
  "lead")

(define (initialize-cli)
  "Perform the usual initialization for stand-alone Lead commands."
  ;; By default don't annoy users with deprecation warnings.  In practice,
  ;; 'define-deprecated' in (ice-9 deprecated) arranges so that those warnings
  ;; are emitted at expansion-time only, but there are cases where they could
  ;; slip through, for instance when interpreting code.
  (unless (getenv "GUILE_WARN_DEPRECATED")
    (debug-disable 'warn-deprecated))

  (bindtextdomain %gettext-domain %localedir)
  (textdomain %gettext-domain)
  (setvbuf (current-output-port) 'line)
  (setvbuf (current-error-port) 'line))

;; Parameters that determine how a translation is performed.
(define-syntax-parameter singular-translation
  (identifier-syntax gettext))
(define-syntax-parameter plural-translation
  (identifier-syntax ngettext))

(define-syntax-rule (with-delayed-translation body ...)
  "Arrange so that uses of @code{l10n} in @var{body} do not translate into a
call to @code{gettext}.  This is useful in cases where one wants to preserve
@code{l10n} markers for @command{xgettext} but delay translation until some
other part of the code is reached."
  (syntax-parameterize ((singular-translation
                         (syntax-rules ()
                           ((_ str) str)))        ;no-op
                        (plural-translation
                         (syntax-rules ()
                           ((_ singular plural n)
                            (syntax-error "delayed translation \
is not applicable to plural forms")))))
    body ...))

;; Localized version of STR.
(define-syntax l10n
  (syntax-rules ()
    ((_ str) (singular-translation str))
    ((_ singular plural n) (plural-translation singular plural n))))

;; Display some text and a newline.
(define-syntax-rule (local-output format-string args ...)
  (begin
    (format #t format-string args ...)
    (newline)))

(define (report-wrong-type-argument proc argument value predicate)
  "Report the given argument type mismatch in call to @var{proc}."
  (local-output (l10n "In call to '~a', value ~S of argument '~a' has the \
wrong type (it should match '~a').")
                proc value argument predicate)

  ;; Also throw the usual 'wrong-type-arg' exception.
  (throw 'wrong-type-arg proc
         "Wrong type for argument '~a': ~S"
         (list argument value)
         (list value)))

(define-syntax-rule (check-argument-types (predicate argument) ...)
  "Check that each of the @var{argument}s matches the corresponding type
@var{predicate}.  Report type mismatches in a comprehensible way."
  (begin
    (unless (predicate argument)
      (report-wrong-type-argument current-binding
                                  'argument argument 'predicate))
    ...))

(define (positive-integer? obj)
  "Return true if @var{obj} is an exact, positive integer."
  (and (integer? obj) (exact? obj) (>= obj 0)))

(define (list-predicate predicate)
  "Return a predicate that returns true when passed a list where each element
matches @var{predicate}."
  (define (matches? obj)
    (match obj
      ((head . tail)
       (and (predicate head) (matches? tail)))
      (() #t)
      (_ #f)))

  matches?)

(define list-of-symbols? (list-predicate symbol?))
(define list-of-strings? (list-predicate string?))

(define (latent-predicate pred)
  "Return a variant of @var{pred} that works both on regular values and on
latent values.  In the latter case, the latent value is *not* \"unpacked\"
since that would amount to evaluating it eagerly."
  (lambda (obj)
    (or (latent-value? obj) (pred obj))))

(define list-of-strings/latent? (latent-predicate list-of-strings?))

(define (optional pred)
  (lambda (obj)
    (or (not obj) (pred obj))))
(define optional-string? (optional string?))
(define optional-integer? (optional integer?))

(define* (display-version #:optional (program-name (program-name)))
  (local-output "~a (~a) ~a" program-name package-name Version)
  ;; TRANSLATORS: '~a' is a placeholder for the copyright year.
  (local-output (l10n "Copyright (C) ~a the PSD Lead authors") 2026)
  (local-output (l10n "\
License AGPLv3+: GNU AGPL version 3 or later <https://gnu.org/licenses/agpl.html>
Upstream GNU dmd code: GNU GPL version 3 or later.
This is free software: you are free to change and redistribute it.
There is NO WARRANTY, to the extent permitted by law.")))

(define program-name
  ;; Name of the program currently executing.
  (make-parameter "lead"))

(define (message-printer color prefix)
  (lambda (message)
    "Print @var{message} to the current error port, prefixing it in standard GNU
error format."
    (define colorize
      (if (color-output? (current-error-port))
          (lambda (str)
            (colorize-string str color))
          identity))

    (format (current-error-port) "~a: ~a: ~a~%" (program-name)
            (colorize (l10n prefix)) message)))

(define print-error-message
  (with-delayed-translation
    (message-printer (color BOLD RED) (l10n "error"))))

(define print-warning
  (with-delayed-translation
    (message-printer (color BOLD MAGENTA) (l10n "warning"))))

(define print-hint
  (with-delayed-translation
    (message-printer (color BOLD CYAN) (l10n "hint"))))

(define-syntax-rule (define-reporter name printer)
  (define-syntax name
    (lambda (s)
      "Report the given error message to stderr in standard GNU error format."
      (syntax-case s (l10n)
        ((_ (l10n message) args (... ...))
         (string? (syntax->datum #'message))
         #'(printer (format #f (l10n message) args (... ...))))))))

(define-reporter report-error print-error-message)
(define-reporter report-warning print-warning)
(define-reporter report-hint print-hint)

(define (call-with-system-error-handling thunk)
  "Call THUNK, catching any 'system-error' exception."
  (catch 'system-error
    thunk
    (lambda (key proc format-string format-args . rest)
      ;; TRANSLATORS: There's actually nothing to translate here.  This msgid
      ;; exists solely because the error-reporting procedure requires it.
      (report-error (l10n "~a")
                    (apply format #f format-string format-args))
      (quit 1))))

(define-syntax-rule (with-system-error-handling body ...)
  "Evaluate BODY in a context where 'system-error' throws are caught and
turned into user error messages."
  (call-with-system-error-handling
   (lambda ()
     body ...)))

(define* (display-line message #:optional (port (current-output-port)))
  "Display MESSAGE followed by a newline to PORT."
  (display message port)
  (newline port))

(define (non-blocking-port port)
  "Return PORT after putting it in non-blocking mode."
  (let ((flags (fcntl port F_GETFL)))
    (fcntl port F_SETFL (logior O_NONBLOCK flags))
    port))

(define (blocking-port port)
  "Return PORT after putting it in non-blocking mode."
  (let ((flags (fcntl port F_GETFL)))
    (fcntl port F_SETFL (logand (lognot O_NONBLOCK) flags))
    port))



;; Home directory of the user.
(define user-homedir
  ;; Look for $HOME first, to allow users to override the defaults.  This is
  ;; notably useful when lead is built in a Guix chroot.
  (or (getenv "HOME")

      ;; When bootstrapping and running as PID 1, /etc/{passwd,shadow} may be
      ;; unavailable.  Gracefully handle that.
      (false-if-exception (passwd:dir (getpwuid (getuid))))
      "/"))

(define %user-cache-dir
  ;; Default cache directory if lead is run as a normal user.
  (string-append (or (getenv "XDG_CACHE_HOME")
                     (string-append user-homedir "/.cache"))
                 "/lead"))

(define %user-config-dir
  ;; Default config directory if lead is run as a normal user.
  (string-append (or (getenv "XDG_CONFIG_HOME")
                     (string-append user-homedir "/.config"))
                 "/lead"))

(define %user-state-dir
  ;; Default state directory if lead is run as a normal user.
  (string-append (or (getenv "XDG_STATE_HOME")
                     (string-append user-homedir "/.local/state"))
                 "/lead"))

(define %user-log-dir
  ;; Default log directory if lead is run as a normal user.
  %user-state-dir)

(define %user-runtime-dir
  ;; Default runtime directory if lead is run as a normal user.
  (string-append (or (getenv "XDG_RUNTIME_DIR")
                     (format #f "/run/user/~s" (getuid)))))

(define (make-bare-init-file target)
  "Return #t if a bare init file was created at TARGET; #f otherwise.

TARGET should be a string representing a filepath + name."
  (with-output-to-file target
    (lambda ()
      (display
       (string-append
        ;; TRANSLATORS: Please keep double semicolons at the beginning of each
        ;; line: they introduce comments in the Scheme language.  Also, keep
        ;; "lead" untranslated.  Thank you!  :-)
        (l10n ";; init.scm -- default lead configuration file.\n")
        "\n"
        (l10n "\
;; Services known to lead:
;; Add new services (defined using 'service') to lead here by
;; providing them as a list to 'register-services'.\n")
        "(register-services (list))\n\n"
        (l10n "\
;; Send lead into the background.\n")
        "(perform-service-action root-service 'daemonize)\n\n"
        (l10n "\
;; Services to start when lead starts:
;; Add the name of each service that should be started to the list
;; below passed to 'for-each'.\n")
        "(start-in-the-background '())\n"))))
  ;; Configuration files may contain credentials or service definitions that
  ;; should not be readable by other users.
  (chmod target #o600)
  #t)

;; Logging.
(define (user-default-log-file)
  "Return the file name of the user's default log file."
  (mkdir-p %user-log-dir #o700)
  (string-append %user-log-dir "/lead.log"))

(define (system-default-log-file)
  "Return the file name of the log file of PID 1."
  (let ((log-directory (in-vicinity %localstatedir "log")))
    (mkdir-p log-directory #o700)
    (in-vicinity log-directory "lead.log")))

(define default-logfile-date-format
  ;; 'strftime' format string to prefix each entry in the log.
  "%Y-%m-%d %H:%M:%S ")

;; Configuration file.
(define (default-config-file)
  "Return the default configuration file---either the user's file, or the
global system configuration file when running as 'root'.  As a side effect,
create a template configuration file if non exists."
  (if (zero? (getuid))
      (string-append %sysconfdir "/lead.scm")
      (let ((config-file (string-append %user-config-dir "/init.scm")))
        (mkdir-p %user-config-dir #o700)
        (if (not (file-exists? config-file))
            (make-bare-init-file config-file))
        config-file)))

;; Socket directory for the system's instance (PID 1).
(define %system-socket-dir
  (string-append %runstatedir "/lead"))

;; The directory where the socket resides.
(define default-socket-dir
  (if (zero? (getuid))
      %system-socket-dir
      (string-append %user-runtime-dir "/lead")))

;; Unix domain socket for receiving commands in lead.
(define default-socket-file
  (string-append default-socket-dir "/socket"))

(define current-socket-file
  ;; The current socket file listened to by 'lead'.
  (make-parameter (or (getenv "LEAD_SOCKET")
                      default-socket-file)))

;; Location of the socket of the system's instance (PID 1).
(define %system-socket-file
  (string-append %system-socket-dir "/socket"))

(define (make-user-module)
  "Return a new module, for use when evaluating the user's configuration,
which has essential bindings pulled in."
  (let ((m (make-fresh-user-module)))
    ;; The typical configuration file wants to do '(service ...)', and
    ;; '(register-services ...)', so provide the relevant bindings by default.
    (module-use! m (resolve-interface '(lead service)))
    m))

(define (primitive-load* file)
  ;; Like 'primitive-load', but in Scheme, so that it does not introduce a
  ;; continuation barrier that would prevent code in FILE from suspending.
  (call-with-port (open file (logior O_CLOEXEC O_RDONLY))
    (lambda (port)
      ;; Honor the "-*- coding: xyz -*-" cookie if any, read as UTF-8
      ;; otherwise.
      (set-port-encoding! port (or (file-encoding port) "UTF-8"))

      (let loop ((result *unspecified*))
        (match (read port)
          ((? eof-object?)
           result)
          (exp
           (loop (primitive-eval exp))))))))

(define (verify-config-file file)
  "Raise an error if FILE is not safe to evaluate as a configuration file.

A configuration file is considered safe when it is owned by the effective
user and not writable by group or others.  This prevents a less privileged
user from injecting code into a configuration file that @command{lead} is
about to evaluate as @code{root}.

Device files such as @file{/dev/null} are accepted as-is since they cannot
carry attacker-controlled content; symbolic links are followed, so the
checks apply to their target."
  (let ((st (catch 'system-error
              (lambda () (stat file))
              (lambda args
                (error "cannot access configuration file" file
                       (strerror (system-error-errno args)))))))
    ;; Only regular files can carry configuration code that persists on disk.
    ;; Special files (notably /dev/null) are passed through unchanged.
    (when (eq? 'regular (stat:type st))
      (unless (= (stat:uid st) (geteuid))
        (error "refusing to load configuration file not owned by the current user"
               file))
      (unless (zero? (logand (stat:perms st) #o022))
        (error "refusing to load configuration file writable by group or others"
               file)))))

(define (load-in-user-module file)
  "Load FILE in a fresh user module that has essential bindings pulled in."
  (verify-config-file file)
  (let ((user-module (make-user-module)))
    (save-module-excursion
     (lambda ()
       (set-current-module user-module)
       (primitive-load* file)))))

(define (eval-in-user-module exp)
  "Eval EXP in a fresh user module that has essential bindings pulled in."
  (let ((user-module (make-user-module)))
    (save-module-excursion
     (lambda ()
       ;; Note: As of Guile 3.0.8, 'eval' is written in C, and is thus a
       ;; continuation barrier.  Use 'primitive-eval' to avoid that.
       (set-current-module user-module)
       (primitive-eval exp)))))

(define current-socket-directory-secure?
  ;; Whether socket directories must be owned by the current user and have
  ;; mode 0700.  'lead.scm' sets this according to its --insecure option so
  ;; that services creating additional sockets (such as the REPL) follow the
  ;; same policy as the main control socket.
  (make-parameter #t))

(define* (verify-dir dir #:key (secure? #t))
  "Check if the directory DIR exists and create it if it is the default
directory, but does not exist.  If SECURE? is false, permissions of the
directory are not checked."
  (and (string=? dir default-socket-dir)
       ;; If it exists already, this is fine, thus ignore errors.
       (catch-system-error
        (mkdir-p default-socket-dir #o700)))
  ;; Check for permissions.
  (when secure?
    (let ((dir-stat (stat dir)))
      (unless (and (= (stat:uid dir-stat) (getuid))
                   (= (stat:perms dir-stat) #o700))
        (report-error (l10n "~a: socket directory has insecure permissions")
                      dir)
        (exit 1)))))
