; Model a nonempty battery bucket prefix by its minimum and maximum.
; The endpoint can be corrected before the next distinct timestamp arrives.
(set-logic QF_LIA)
(define-fun min2 ((x Int) (y Int)) Int (ite (< x y) x y))
(define-fun max2 ((x Int) (y Int)) Int (ite (> x y) x y))
(declare-const first Int)
(declare-const lo Int)
(declare-const hi Int)
(declare-const endpoint Int)
(declare-const correction Int)
(assert (and (<= 0 lo) (<= lo first) (<= first hi) (<= hi 100)
             (<= 0 endpoint) (<= endpoint 100) (<= 0 correction) (<= correction 100)))
; Previous eager compaction could discard a previous low when the endpoint superseded it.
(push)
(assert (= first hi))
(assert (< endpoint lo))
(assert (distinct (min2 first correction) (min2 lo correction)))
(check-sat) ; sat
(get-value (first lo hi endpoint correction))
(pop)
; Delayed compaction retains the prefix extremes before appending a replaceable endpoint.
; No interior point of the prefix can change either extremum, for any correction.
(declare-const interior Int)
(assert (and (<= lo interior) (<= interior hi)))
(assert (or (distinct (min2 lo correction) (min2 (min2 lo interior) correction))
            (distinct (max2 hi correction) (max2 (max2 hi interior) correction))))
(check-sat) ; unsat
