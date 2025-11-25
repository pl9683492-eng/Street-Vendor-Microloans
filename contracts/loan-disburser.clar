;; title: loan-disburser
;; version: 1.0.0
;; summary: Issues microloans with dynamic group-based interest.
;; description: Self-contained microloan disburser with simple group performance tracking.

;; -------------------------------------------------------------
;; constants
;; -------------------------------------------------------------

(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_UNKNOWN_LOAN (err u101))
(define-constant ERR_INVALID_AMOUNT (err u102))
(define-constant ERR_ALREADY_CLOSED (err u103))

(define-constant DEFAULT_BASE_RATE_BPS u500)    ;; 5.00%
(define-constant DEFAULT_PENALTY_RATE_BPS u200) ;; +2.00% when a group has defaults
(define-constant BPS_DENOMINATOR u10000)

;; -------------------------------------------------------------
;; data vars
;; -------------------------------------------------------------

(define-data-var next-loan-id uint u1)

;; -------------------------------------------------------------
;; data maps
;; -------------------------------------------------------------

;; Per-loan record
(define-map loans
  { id: uint }
  {
    borrower: principal,
    group-id: uint,
    principal: uint,
    interest-rate-bps: uint,
    outstanding-principal: uint,
    outstanding-interest: uint,
    start-block: uint,
    due-block: uint,
    is-defaulted: bool,
    is-repaid: bool
  }
)

;; Aggregate group performance state
(define-map groups
  { id: uint }
  {
    total-loans: uint,
    total-defaulted: uint,
    cumulative-performance: int
  }
)

;; Simple borrower-level summary to aid off-chain analytics
(define-map borrower-summary
  { borrower: principal }
  {
    total-borrowed: uint,
    total-repaid: uint,
    active-loans: uint
  }
)

;; -------------------------------------------------------------
;; private helper functions
;; -------------------------------------------------------------

(define-private (calculate-group-rate (total-loans uint) (total-defaulted uint))
  (if (> total-defaulted u0)
      (+ DEFAULT_BASE_RATE_BPS DEFAULT_PENALTY_RATE_BPS)
      DEFAULT_BASE_RATE_BPS))

(define-private (ensure-group (group-id uint))
  (match (map-get? groups { id: group-id })
    group (ok group)
    (begin
      (map-set groups
        { id: group-id }
        {
          total-loans: u0,
          total-defaulted: u0,
          cumulative-performance: 0
        })
      (ok {
        total-loans: u0,
        total-defaulted: u0,
        cumulative-performance: 0
      }))))

(define-private (update-borrower-summary-on-create
  (borrower principal)
  (principal-amount uint))
  (let
    (
      (existing (map-get? borrower-summary { borrower: borrower }))
      (summary
        (match existing
          current
          {
            total-borrowed: (+ (get total-borrowed current) principal-amount),
            total-repaid: (get total-repaid current),
            active-loans: (+ (get active-loans current) u1)
          }
          {
            total-borrowed: principal-amount,
            total-repaid: u0,
            active-loans: u1
          }))
    )
    (map-set borrower-summary { borrower: borrower } summary)))

(define-private (update-borrower-summary-on-repay
  (borrower principal)
  (repaid-amount uint)
  (loan-closed bool))
  (let
    (
      (existing (map-get? borrower-summary { borrower: borrower }))
      (summary
        (match existing
          current
          {
            total-borrowed: (get total-borrowed current),
            total-repaid: (+ (get total-repaid current) repaid-amount),
            active-loans:
              (if loan-closed
                  (if (> (get active-loans current) u0)
                      (- (get active-loans current) u1)
                      u0)
                  (get active-loans current))
          }
          {
            total-borrowed: u0,
            total-repaid: repaid-amount,
            active-loans: (if loan-closed u0 u1)
          }))
    )
    (map-set borrower-summary { borrower: borrower } summary)))

(define-private (bool-to-uint (b bool))
  (if b u1 u0))

;; -------------------------------------------------------------
;; public functions
;; -------------------------------------------------------------

;; Create a new loan for the transaction sender.
;; The interest rate depends on the current group performance.
(define-public (request-loan
  (group-id uint)
  (principal-amount uint)
  (duration uint))
  (if (<= principal-amount u0)
      ERR_INVALID_AMOUNT
      (let
        (
          (group (unwrap! (ensure-group group-id) ERR_UNKNOWN_LOAN))
          (rate-bps (calculate-group-rate (get total-loans group) (get total-defaulted group)))
          (loan-id (var-get next-loan-id))
          (start stacks-block-height)
          (due (+ stacks-block-height duration))
          (interest (/ (* principal-amount rate-bps) BPS_DENOMINATOR))
        )
        (begin
          (map-set loans
            { id: loan-id }
            {
              borrower: tx-sender,
              group-id: group-id,
              principal: principal-amount,
              interest-rate-bps: rate-bps,
              outstanding-principal: principal-amount,
              outstanding-interest: interest,
              start-block: start,
              due-block: due,
              is-defaulted: false,
              is-repaid: false
            })
          (map-set groups
            { id: group-id }
            {
              total-loans: (+ (get total-loans group) u1),
              total-defaulted: (get total-defaulted group),
              cumulative-performance: (get cumulative-performance group)
            })
          (update-borrower-summary-on-create tx-sender principal-amount)
          (var-set next-loan-id (+ loan-id u1))
          (ok loan-id)))))

;; Repay all or part of an existing loan.
(define-public (repay-loan (loan-id uint) (amount uint))
  (if (<= amount u0)
      ERR_INVALID_AMOUNT
      (let
        (
          (maybe-loan (map-get? loans { id: loan-id }))
        )
        (match maybe-loan
          loan
          (if (not (is-eq tx-sender (get borrower loan)))
              ERR_UNAUTHORIZED
              (if (or (get is-defaulted loan) (get is-repaid loan))
                  ERR_ALREADY_CLOSED
                  (let
                    (
                      (total-outstanding
                        (+ (get outstanding-principal loan) (get outstanding-interest loan)))
                      (pay-amount (if (> amount total-outstanding) total-outstanding amount))
                      (interest-left (get outstanding-interest loan))
                      (principal-left (get outstanding-principal loan))
                      (new-interest
                        (if (>= pay-amount interest-left)
                            u0
                            (- interest-left pay-amount)))
                      (principal-payment
                        (if (>= pay-amount interest-left)
                            (- pay-amount interest-left)
                            u0))
                      (new-principal
                        (if (> principal-payment u0)
                            (- principal-left principal-payment)
                            principal-left))
                      (new-total (- total-outstanding pay-amount))
                      (fully-repaid (is-eq new-total u0))
                    )
                    (begin
                      (map-set loans
                        { id: loan-id }
                        {
                          borrower: (get borrower loan),
                          group-id: (get group-id loan),
                          principal: (get principal loan),
                          interest-rate-bps: (get interest-rate-bps loan),
                          outstanding-principal: new-principal,
                          outstanding-interest: new-interest,
                          start-block: (get start-block loan),
                          due-block: (get due-block loan),
                          is-defaulted: (get is-defaulted loan),
                          is-repaid: fully-repaid
                        })
                      (update-borrower-summary-on-repay (get borrower loan) pay-amount fully-repaid)
                      (ok fully-repaid)))))
          ERR_UNKNOWN_LOAN))))

;; Mark a loan as defaulted once its due block has passed and it is unpaid.
(define-public (mark-default (loan-id uint))
  (let
    (
      (maybe-loan (map-get? loans { id: loan-id }))
    )
    (match maybe-loan
      loan
      (let
        ((now stacks-block-height))
        (if (or (get is-repaid loan) (get is-defaulted loan))
            ERR_ALREADY_CLOSED
            (if (< now (get due-block loan))
                ERR_INVALID_AMOUNT
                (let
                  (
                    (group-id (get group-id loan))
                    (group (unwrap! (ensure-group group-id) ERR_UNKNOWN_LOAN))
                  )
                  (begin
                    (map-set loans
                      { id: loan-id }
                      {
                        borrower: (get borrower loan),
                        group-id: group-id,
                        principal: (get principal loan),
                        interest-rate-bps: (get interest-rate-bps loan),
                        outstanding-principal: (get outstanding-principal loan),
                        outstanding-interest: (get outstanding-interest loan),
                        start-block: (get start-block loan),
                        due-block: (get due-block loan),
                        is-defaulted: true,
                        is-repaid: (get is-repaid loan)
                      })
                    (map-set groups
                      { id: group-id }
                      {
                        total-loans: (get total-loans group),
                        total-defaulted: (+ (get total-defaulted group) u1),
                        cumulative-performance:
                          (- (get cumulative-performance group)
                             (to-int (bool-to-uint true)))
                      })
                    (ok true))))))
      ERR_UNKNOWN_LOAN)))

;; -------------------------------------------------------------
;; read only functions
;; -------------------------------------------------------------

(define-read-only (get-loan (loan-id uint))
  (map-get? loans { id: loan-id }))

(define-read-only (get-group-stats (group-id uint))
  (map-get? groups { id: group-id }))

(define-read-only (get-borrower-summary (borrower principal))
  (map-get? borrower-summary { borrower: borrower }))

(define-read-only (get-loan-rate-bps (loan-id uint))
  (match (map-get? loans { id: loan-id })
    loan (some (get interest-rate-bps loan))
    none))

(define-read-only (get-group-effective-rate-bps (group-id uint))
  (match (map-get? groups { id: group-id })
    group (calculate-group-rate (get total-loans group) (get total-defaulted group))
    DEFAULT_BASE_RATE_BPS))

(define-read-only (get-next-loan-id)
  (var-get next-loan-id))
