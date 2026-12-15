;; SPDX-License-Identifier: AGPL-3.0-or-later
;;
;; Pinned Guix revision used for reproducible builds and CI.
;;
;; Use it explicitly:
;;
;;   guix time-machine -C .guix/channels.scm -- build -f guix.scm
;;   guix time-machine -C .guix/channels.scm -- shell -m .guix/manifest.scm
;;
;; Bump the commit deliberately and re-run the full test suite when doing so.
;; The introduction is inherited from %default-channels so that channel
;; authentication remains enabled.

(use-modules (guix channels))

(list
 (channel
  (inherit (car %default-channels))
  (name 'guix)
  (url "https://git.savannah.gnu.org/git/guix.git")
  (branch "master")
  (commit "667272eb038c2275451a275d6007b4981dcfabcb")))
