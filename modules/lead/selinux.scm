;; selinux.scm -- SELinux integration.
;; Copyright © 2026 coopi <coldsideofyourpillow@disroot.org>
;;
;; This file is part of the GNU Shepherd.
;;
;; The GNU Shepherd is free software; you can redistribute it and/or modify it
;; under the terms of the GNU General Public License as published by
;; the Free Software Foundation; either version 3 of the License, or (at
;; your option) any later version.
;;
;; The GNU Shepherd is distributed in the hope that it will be useful, but
;; WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with the GNU Shepherd.  If not, see <https://www.gnu.org/licenses/>.

(define-module (shepherd selinux)
  #:use-module (rnrs bytevectors)
  #:use-module (shepherd support)
  #:use-module ((shepherd system) #:select (%selinux-library))
  #:use-module (srfi srfi-26)
  #:use-module (system foreign)
  #:export (selinux-available?
            selinux-enabled?
            selinux-policy-loaded?
            initialize-selinux
            selinux-executable-context
            set-selinux-current-context
            set-selinux-exec-context))

(define %library-file (%selinux-library))

(define %library
  (and %library-file
       (catch #t
         (lambda ()
           (dynamic-link %library-file))
         (const #f))))

(define (raise-system-error name errno)
  (throw 'system-error name "~A"
         (list (strerror errno)) (list errno)))

(define (missing-foreign-procedure name)
  (lambda _
    (report-error (l10n "libselinux lacks required symbol '~a'") name)
    (raise-system-error name ENOSYS)))

(define (foreign-procedure return-type name argument-types)
  "Return a procedure wrapping libselinux function NAME.
If NAME cannot be resolved, return a procedure that throws ENOSYS."
  (if %library
      (catch #t
        (lambda ()
          (pointer->procedure return-type
                              (dynamic-func name %library)
                              argument-types
                              #:return-errno? #t))
        (const (missing-foreign-procedure name)))
      (missing-foreign-procedure name)))

(define %is-selinux-enabled
  (foreign-procedure int "is_selinux_enabled" '()))
(define %freecon
  (foreign-procedure void "freecon" '(*)))
(define %getcon-raw
  (foreign-procedure int "getcon_raw" '(*)))
(define %getfilecon-raw
  (foreign-procedure int "getfilecon_raw" '(* *)))
(define %selinux-init-load-policy
  (foreign-procedure int "selinux_init_load_policy" '(*)))
(define %string-to-security-class
  (foreign-procedure unsigned-short "string_to_security_class" '(*)))
(define %security-compute-create-raw
  (foreign-procedure int "security_compute_create_raw"
                     (list '* '* unsigned-short '*)))
(define %setcon-raw
  (foreign-procedure int "setcon_raw" '(*)))
(define %setexeccon-raw
  (foreign-procedure int "setexeccon_raw" '(*)))

(define (selinux-available?)
  "Return true when libselinux can be loaded dynamically."
  (and %library #t))

(define (selinux-enabled?)
  "Return true when the kernel reports that SELinux is enabled."
  (and (selinux-available?)
       (call-with-values %is-selinux-enabled
         (lambda (result _)
           (> result 0)))))

(define (call-with-context getter proc)
  "Call GETTER with a char ** and pass its returned context to PROC."
  ;; Keep STORAGE live until GETTER and FREECON have both returned.
  (let* ((storage (make-bytevector (sizeof '*) 0))
         (box (bytevector->pointer storage)))
    (call-with-values (lambda () (getter box))
      (lambda (result _)
        (and (>= result 0)
             (let ((pointer (dereference-pointer box)))
               (and (not (null-pointer? pointer))
                    (dynamic-wind
                      (const #t)
                      (lambda () (proc (pointer->string pointer)))
                      (lambda ()
                        (call-with-values (lambda () (%freecon pointer))
                          (lambda _ #t)))))))))))

(define (selinux-current-context)
  "Return the current raw SELinux process context, or #f when unavailable."
  (and (selinux-available?)
       (call-with-context (lambda (box) (%getcon-raw box)) identity)))

(define (selinux-file-context file)
  "Return FILE's raw SELinux context, or #f when unavailable."
  (and (selinux-available?)
       (call-with-context
        (lambda (box)
          (%getfilecon-raw (string->pointer file) box))
        identity)))

(define (selinux-policy-loaded?)
  "Return true when an SELinux policy has already been loaded."
  (let ((context (selinux-current-context)))
    ;; Before the initial policy load, the kernel reports the unresolved
    ;; initial SID as the literal string "kernel".
    (and context (not (string=? context "kernel")))))

(define (initialize-selinux)
  "Initialize SELinux for PID 1 and return a status symbol.

Policy selection and enforcing mode follow libselinux's standard
/etc/selinux/config configuration.

Return one of 'unavailable, 'old-policy, 'disabled, or 'loaded.  If loading an
enforcing policy fails before any policy has been loaded, raise an error.  If a
previous policy is active, leave it in place, as init systems must do when a
real-root policy reload fails."
  (if (not (selinux-available?))
      'unavailable
      (let ((initialized? (selinux-policy-loaded?))
            (enforce (make-bytevector (sizeof int) 0)))
        ;; Do not call 'is_selinux_enabled' before the initial load:
        ;; libselinux mounts selinuxfs as part of this operation.
        (call-with-values
            (lambda ()
              (%selinux-init-load-policy (bytevector->pointer enforce)))
          (lambda (result _)
            (cond ((zero? result)
                   'loaded)
                  ((and (> (bytevector-s32-native-ref enforce 0) 0)
                        (not initialized?))
                   ;; selinux_init_load_policy does not reliably set errno.
                   (raise-system-error "selinux_init_load_policy" EIO))
                  (initialized?
                   'old-policy)
                  (else
                   'disabled)))))))

(define (selinux-executable-context file)
  "Return the raw process context policy computes for executing FILE.
Return #f when SELinux is disabled or the context cannot be computed."
  (and (selinux-enabled?)
       (let ((source (selinux-current-context))
             (target (selinux-file-context file)))
         (and source target
              (call-with-values
                  (lambda ()
                    (%string-to-security-class (string->pointer "process")))
                (lambda (class _)
                  (and (not (zero? class))
                       (call-with-context
                        (lambda (box)
                          (%security-compute-create-raw
                           (string->pointer source)
                           (string->pointer target)
                           class box))
                        identity))))))))

(define (libselinux-unavailable)
  (report-error (l10n "SELinux context requested but libselinux is unavailable"))
  (raise-system-error "libselinux" ENOSYS))

(define (set-selinux-current-context context)
  "Set the current process to raw SELinux CONTEXT.
Return true when CONTEXT is active and #f when SELinux is disabled."
  (cond ((not (selinux-available?))
         (libselinux-unavailable))
        ((not (selinux-enabled?))
         #f)
        (else
         (let ((current (selinux-current-context)))
           (or (and current (string=? current context))
               (call-with-values
                   (lambda () (%setcon-raw (string->pointer context)))
                 (lambda (result errno)
                   (or (zero? result)
                       (raise-system-error "setcon_raw" errno)))))))))

(define (set-selinux-exec-context context)
  "Set raw SELinux CONTEXT for the next exec, when SELinux is enabled.
Return true when a context was installed and #f when SELinux is disabled."
  (cond ((not (selinux-available?))
         (libselinux-unavailable))
        ((not (selinux-enabled?))
         #f)
        (else
         (call-with-values
             (lambda () (%setexeccon-raw (string->pointer context)))
           (lambda (result errno)
             (or (zero? result)
                 (raise-system-error "setexeccon_raw" errno)))))))
