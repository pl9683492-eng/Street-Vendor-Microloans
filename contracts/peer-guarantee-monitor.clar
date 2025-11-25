;; title: peer-guarantee-monitor
;; version: 1.0.0
;; summary: Tracks peer group payments, defaults, and collective liability.
;; description: Self-contained tracker for group-level and member-level guarantee behavior.

;; -------------------------------------------------------------
;; constants
;; -------------------------------------------------------------

(define-constant ERR_GROUP_EXISTS (err u200))
(define-constant ERR_GROUP_UNKNOWN (err u201))
(define-constant ERR_MEMBER_EXISTS (err u202))
(define-constant ERR_MEMBER_UNKNOWN (err u203))
(define-constant ERR_BAD_AMOUNT (err u204))

;; -------------------------------------------------------------
;; data vars
;; -------------------------------------------------------------

;; An incrementing identifier for anonymized group references can be
;; added later. For now, groups are identified directly by uint.

;; -------------------------------------------------------------
;; data maps
;; -------------------------------------------------------------

;; Aggregate group-level metrics used for off-chain monitoring.
(define-map groups
  { id: uint }
  {
    total-members: uint,
    total-payments: uint,
    total-defaults: uint,
    total-liability: uint
  }
)

;; Per-member statistics inside each group.
(define-map member-stats
  { group-id: uint, member: principal }
  {
    paid: uint,
    defaulted: uint,
    liability-share: uint,
    is-active: bool
  }
)

;; -------------------------------------------------------------
;; private helper functions
;; -------------------------------------------------------------

(define-private (ensure-group-exists (group-id uint))
  (match (map-get? groups { id: group-id })
    group (ok group)
    ERR_GROUP_UNKNOWN))

(define-private (ensure-member-exists (group-id uint) (member principal))
  (match (map-get? member-stats { group-id: group-id, member: member })
    stats (ok stats)
    ERR_MEMBER_UNKNOWN))

(define-private (validate-amount (amount uint))
  (if (<= amount u0)
      ERR_BAD_AMOUNT
      (ok true)))

;; -------------------------------------------------------------
;; public functions
;; -------------------------------------------------------------

;; Register a new peer guarantee group by id.
(define-public (register-group (group-id uint))
  (let
    (
      (existing (map-get? groups { id: group-id }))
    )
    (match existing
      some-group ERR_GROUP_EXISTS
      (begin
        (map-set groups
          { id: group-id }
          {
            total-members: u0,
            total-payments: u0,
            total-defaults: u0,
            total-liability: u0
          })
        (ok true)))))

;; Add a member to a given group.
(define-public (add-member (group-id uint) (member principal))
  (let
    (
      (group (unwrap! (ensure-group-exists group-id) ERR_GROUP_UNKNOWN))
      (existing (map-get? member-stats { group-id: group-id, member: member }))
    )
    (match existing
      stats ERR_MEMBER_EXISTS
      (begin
        (map-set member-stats
          { group-id: group-id, member: member }
          {
            paid: u0,
            defaulted: u0,
            liability-share: u0,
            is-active: true
          })
        (map-set groups
          { id: group-id }
          {
            total-members: (+ (get total-members group) u1),
            total-payments: (get total-payments group),
            total-defaults: (get total-defaults group),
            total-liability: (get total-liability group)
          })
        (ok true)))))

;; Mark a member as inactive without removing historical statistics.
(define-public (deactivate-member (group-id uint) (member principal))
  (let
    (
      (stats (unwrap! (ensure-member-exists group-id member) ERR_MEMBER_UNKNOWN))
    )
    (begin
      (map-set member-stats
        { group-id: group-id, member: member }
        {
          paid: (get paid stats),
          defaulted: (get defaulted stats),
          liability-share: (get liability-share stats),
          is-active: false
        })
      (ok true))))

;; Record a payment made by a member toward their group obligations.
(define-public (record-payment (group-id uint) (member principal) (amount uint))
  (begin
    (try! (validate-amount amount))
    (let
      (
        (group (unwrap! (ensure-group-exists group-id) ERR_GROUP_UNKNOWN))
        (stats (unwrap! (ensure-member-exists group-id member) ERR_MEMBER_UNKNOWN))
      )
      (begin
        (map-set member-stats
          { group-id: group-id, member: member }
          {
            paid: (+ (get paid stats) amount),
            defaulted: (get defaulted stats),
            liability-share: (get liability-share stats),
            is-active: (get is-active stats)
          })
        (map-set groups
          { id: group-id }
          {
            total-members: (get total-members group),
            total-payments: (+ (get total-payments group) amount),
            total-defaults: (get total-defaults group),
            total-liability: (get total-liability group)
          })
        (ok true)))))

;; Record a default amount for a given member.
;; The full default amount is also counted as that member's liability share
;; to keep the logic simple and self-contained.
(define-public (record-default (group-id uint) (member principal) (amount uint))
  (begin
    (try! (validate-amount amount))
    (let
      (
        (group (unwrap! (ensure-group-exists group-id) ERR_GROUP_UNKNOWN))
        (stats (unwrap! (ensure-member-exists group-id member) ERR_MEMBER_UNKNOWN))
      )
      (begin
        (map-set member-stats
          { group-id: group-id, member: member }
          {
            paid: (get paid stats),
            defaulted: (+ (get defaulted stats) amount),
            liability-share: (+ (get liability-share stats) amount),
            is-active: (get is-active stats)
          })
        (map-set groups
          { id: group-id }
          {
            total-members: (get total-members group),
            total-payments: (get total-payments group),
            total-defaults: (+ (get total-defaults group) amount),
            total-liability: (+ (get total-liability group) amount)
          })
        (ok true)))))

;; -------------------------------------------------------------
;; read only functions
;; -------------------------------------------------------------

(define-read-only (get-group-summary (group-id uint))
  (map-get? groups { id: group-id }))

(define-read-only (get-member-summary (group-id uint) (member principal))
  (map-get? member-stats { group-id: group-id, member: member }))

(define-read-only (get-group-ratios (group-id uint))
  (match (map-get? groups { id: group-id })
    group
    (some
      (let
        (
          (payments (get total-payments group))
          (defaults (get total-defaults group))
        )
        {
          payment-total: payments,
          default-total: defaults
        }))
    none))

(define-read-only (is-member-active (group-id uint) (member principal))
  (match (map-get? member-stats { group-id: group-id, member: member })
    stats (get is-active stats)
    false))

(define-read-only (get-group-size (group-id uint))
  (match (map-get? groups { id: group-id })
    group (some (get total-members group))
    none))
