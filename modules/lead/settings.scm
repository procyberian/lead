;; settings.scm -- Customizable settings of a service.
;; Copyright (C) 2026 Ludovic Courtès <ludo@gnu.org>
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

(define-module (shepherd settings)
  #:use-module ((shepherd support) #:select (check-argument-types
                                             list-predicate
                                             formatted-message
                                             l10n))
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-9)
  #:use-module (srfi srfi-34)
  #:use-module (srfi srfi-35)
  #:use-module (ice-9 match)
  #:use-module (ice-9 vlist)
  #:export (setting
            setting?
            setting-name
            setting-type
            setting-default-value
            setting-documentation

            type?
            type-name
            type-checks?
            arguments->typed-value

            panel
            panel?
            panel-setting
            panel-settings
            change-panel-setting
            panel-setting-value
            reset-panel-settings

            list-of-settings?
            &boolean
            &integer
            &string
            &optional-string
            &string-list

            unknown-setting-error?
            unknown-setting-error-name
            unknown-setting-error-panel))

;; Data type usable for a setting.
(define-record-type <type>
  (type name predicate from-strings)
  type?
  (name         type-name)
  (predicate    type-predicate)
  (from-strings type-value-from-strings))

(define (type-checks? type value)
  "Return true if @var{value} matches @var{type}."
  ((type-predicate type) value))

(define (arguments->typed-value type lst)
  "Parse @var{lst}, a list of strings pass as arguments to the @code{set} action,
and return the corresponding Scheme value that matches @var{type}.  Throw to
'wrong-type-arg if @var{lst} could not be parsed as a value of @var{type}."
  ((type-value-from-strings type) lst))

(define (wrong-type-arg type str)
  (throw 'wrong-type-arg "arguments->typed-value"
         "Wrong type for setting: ~S (expecting '~a')"
         (list str type)
         (list str)))

(define arguments->boolean
  (match-lambda
    (("on") #t) (("off") #f)
    (obj (wrong-type-arg 'boolean obj))))

(define (arguments->integer lst)
  (match lst
    ((str)
     (match (string->number str)
       (#f (wrong-type-arg 'integer str))
       ((? inexact?) (wrong-type-arg 'integer str))
       ((? integer? x) x)))
    (_
     (wrong-type-arg 'integer lst))))

(define arguments->string
  (match-lambda
    ((str) str)
    (lst (wrong-type-arg 'string lst))))

(define arguments->optional-string
  (match-lambda
    (() #f)
    ((str) str)
    (lst (wrong-type-arg 'optional-string lst))))

(define list-of-strings? (list-predicate string?))
(define string-or-false? (lambda (x) (or (not x) (string? x))))

(define &boolean (type 'boolean boolean? arguments->boolean))
(define &integer (type 'integer integer? arguments->integer))
(define &string (type 'string string? arguments->string))
(define &optional-string
  (type 'optional-string string-or-false? arguments->optional-string))
(define &string-list (type 'string-list list-of-strings? identity))

;; A "setting" has a name, type, and default value.
(define-record-type <setting>
  (make-setting name type default documentation)
  setting?
  (name          setting-name)
  (type          setting-type)
  (default       setting-default-value)
  (documentation setting-documentation))

(define* (setting name type default #:key (documentation ""))
  "Return a new setting called @var{name}, a symbol, with the given
@var{type}, a type object such as @code{&boolean} or @code{&integer}, with
@var{default} as its default value, and @var{documentation} describing it."
  (check-argument-types (symbol? name)
                        (type? type)
                        (string? documentation))
  (validate-type type name default)
  (make-setting name type default documentation))

(define-condition-type &unknown-setting-error &error
  unknown-setting-error?
  (name   unknown-setting-error-name)
  (panel  unknown-setting-error-panel))

(define (validate-type type name value)
  (unless (type-checks? type value)
    (throw 'wrong-type-arg "change-setting"
           "Wrong type for setting '~a': ~S"
           (list name value)
           (list value)))
  (values))

(define (validate-setting-type setting value)
  (validate-type (setting-type setting)
                 (setting-name setting)
                 value))

;; A "panel" is a group of settings with possibly custom values.  The group of
;; <setting> records is the "interface" of the panel---the settings that can
;; be customized on this panel.
(define-record-type <panel>
  (%panel settings names values)
  panel?
  (settings  panel-settings)                      ;<setting>*
  (names     panel-names)                         ;vhash
  (values    panel-values))                       ;alist

(define list-of-settings? (list-predicate setting?))
(define (key/value-pairs? lst)
  (match lst
    ((((? symbol?) . _) ...) #t)
    (_ #f)))

(define (panel settings)
  "Return a new panel for the given @var{settings}, a list of settings."
  (check-argument-types (list-of-settings? settings))
  (%panel settings
          (fold (lambda (setting names)
                  (vhash-consq (setting-name setting) setting names))
                vlist-null
                settings)
          '()))

(define (change-panel-setting panel name value)
  "Change the value of setting @var{name} in @var{panel} to @var{value}.
Return two values: the updated panel and the former value of that setting.
Raise an exception if @var{value} has the wrong type or if @var{name} could
not defined in @var{panel}."
  (let ((setting (panel-setting panel name)))
    (validate-setting-type setting value)
    (values (%panel (panel-settings panel)
                    (panel-names panel)
                    (alist-cons name value
                                (alist-delete name (panel-values panel))))
            (or (assoc-ref (panel-values panel) name)
                (setting-default-value setting)))))

(define (panel-setting panel name)
  "Return the setting called @var{name} in @var{panel}.  Raise a
@code{&unknown-setting-error} exception if it could not be found."
  (match (vhash-assq name (panel-names panel))
    (#f (raise
         (make-compound-condition
          (condition
           (&unknown-setting-error (name name)
                                   (panel panel)))
          (formatted-message (l10n "~a: unknown service setting")
                             name))))
    ((_ . setting) setting)))

(define (panel-setting-value panel name)
  "Return the value associated with setting @var{name}, a symbol, in @var{panel}."
  (or (assoc-ref (panel-values panel) name)
      (setting-default-value (panel-setting panel name))))

(define (reset-panel-settings panel)
  "Reset all the settings of @var{panel} to their default value."
  (%panel (panel-settings panel)
          (panel-names panel)
          '()))
