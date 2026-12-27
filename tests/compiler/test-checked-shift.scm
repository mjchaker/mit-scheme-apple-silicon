#| -*-Scheme-*-

Copyright (C) 1986, 1987, 1988, 1989, 1990, 1991, 1992, 1993, 1994,
    1995, 1996, 1997, 1998, 1999, 2000, 2001, 2002, 2003, 2004, 2005,
    2006, 2007, 2008, 2009, 2010, 2011, 2012, 2013, 2014, 2015, 2016,
    2017, 2018, 2019, 2020, 2021, 2022 Massachusetts Institute of
    Technology

This file is part of MIT/GNU Scheme.

MIT/GNU Scheme is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or (at
your option) any later version.

MIT/GNU Scheme is distributed in the hope that it will be useful, but
WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
General Public License for more details.

You should have received a copy of the GNU General Public License
along with MIT/GNU Scheme; if not, write to the Free Software
Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA 02110-1301,
USA.

|#

;;;; Test of overflow-checked left shifts by constants

(declare (usual-integrations))

;;; The compiler open-codes (SHIFT-LEFT x <constant>) as a fixnum shift
;;; with an overflow check, falling back to generic arithmetic.  On
;;; x86-64 the shift is an IMUL by 2^n, and once n >= 31 the multiplier
;;; no longer fits in IMUL's signed 32-bit immediate.  The code is
;;; compiled inside each test so that an assembler error is reported
;;; against the shift that caused it.

(define test-env
  (the-environment))

(define assert-compiled-procedure
  (predicate-assertion compiled-procedure? 'compiled-procedure?))

(define (compile-shift n)
  (eval (compile-scode
	 (syntax&integrate `(lambda (x) (shift-left x ,n))
			   '((usual-integrations))
			   test-env))
	test-env))

(define (check-shift n)
  (let* ((procedure (compile-shift n))
	 (multiplier (expt 2 n))
	 ;; Largest magnitudes whose shifts are still fixnums.
	 (max-ok (quotient (fix:largest-value) multiplier))
	 (min-ok (quotient (fix:smallest-value) multiplier)))
    (assert-compiled-procedure procedure)
    (for-each (lambda (x)
		(assert-eqv (procedure x) (* x multiplier)))
	      (list 0 1 -1 3 -3 123 -123
		    (- max-ok 1) max-ok (+ max-ok 1)
		    (- min-ok 1) min-ok (+ min-ok 1)
		    (fix:largest-value)
		    (fix:smallest-value)
		    ;; Not fixnums, so these skip the open-coded shift.
		    (+ (fix:largest-value) 1)
		    (- (fix:smallest-value) 1)))))

(define-test 'checked-left-shift
  (map (lambda (n)
	 (lambda ()
	   (check-shift n)))
       ;; 56 is the largest shift open-coded with 58-bit fixnums.
       '(1 2 8 29 30 31 32 33 47 55 56 57 58)))
