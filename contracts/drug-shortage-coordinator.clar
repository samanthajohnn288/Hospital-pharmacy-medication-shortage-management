;; Hospital Pharmacy Medication Shortage Management Contract
;; Monitor drug availability, identify shortages, coordinate substitutions, communicate with providers, and ensure continuity of care

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-DRUG-NOT-FOUND (err u101))
(define-constant ERR-SHORTAGE-NOT-FOUND (err u102))
(define-constant ERR-SUBSTITUTION-NOT-FOUND (err u103))
(define-constant ERR-PROVIDER-NOT-FOUND (err u104))
(define-constant ERR-ALREADY-EXISTS (err u105))
(define-constant ERR-INVALID-STATUS (err u106))
(define-constant ERR-INVALID-SEVERITY (err u107))
(define-constant ERR-ALREADY-ACKNOWLEDGED (err u108))
(define-constant ERR-NOT-ACKNOWLEDGED (err u109))

;; Shortage Status
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-MONITORING u2)
(define-constant STATUS-RESOLVED u3)
(define-constant STATUS-CRITICAL u4)

;; Shortage Severity
(define-constant SEVERITY-CRITICAL u1)
(define-constant SEVERITY-HIGH u2)
(define-constant SEVERITY-MODERATE u3)
(define-constant SEVERITY-LOW u4)

;; Data Variables
(define-data-var drug-counter uint u0)
(define-data-var shortage-counter uint u0)
(define-data-var substitution-counter uint u0)
(define-data-var notification-counter uint u0)

;; Data Maps

;; Drug Inventory
(define-map drugs
  { drug-id: uint }
  {
    drug-name: (string-ascii 100),
    generic-name: (string-ascii 100),
    strength: (string-ascii 50),
    dosage-form: (string-ascii 50),
    current-quantity: uint,
    reorder-threshold: uint,
    is-critical: bool,
    registered-at: uint
  }
)

;; Drug Shortages
(define-map shortages
  { shortage-id: uint }
  {
    drug-id: uint,
    severity: uint,
    status: uint,
    quantity-available: uint,
    estimated-duration: uint,
    reported-at: uint,
    resolved-at: (optional uint),
    reported-by: principal,
    notes: (string-ascii 300),
    vendor-contacted: bool
  }
)

;; Therapeutic Substitutions
(define-map substitutions
  { substitution-id: uint }
  {
    shortage-id: uint,
    original-drug-id: uint,
    substitute-drug-id: uint,
    equivalency-ratio: uint,
    approved: bool,
    approved-by: (optional principal),
    approved-at: (optional uint),
    clinical-notes: (string-ascii 300),
    registered-at: uint
  }
)

;; Provider Notifications
(define-map notifications
  { notification-id: uint }
  {
    shortage-id: uint,
    provider-id: principal,
    message: (string-ascii 300),
    sent-at: uint,
    acknowledged: bool,
    acknowledged-at: (optional uint)
  }
)

;; Providers
(define-map providers
  { provider-id: principal }
  {
    name: (string-ascii 100),
    department: (string-ascii 50),
    active: bool,
    notifications-received: uint,
    registered-at: uint
  }
)

;; Pharmacists
(define-map pharmacists
  { pharmacist-id: principal }
  {
    name: (string-ascii 100),
    role: (string-ascii 50),
    active: bool,
    shortages-reported: uint,
    registered-at: uint
  }
)

;; Admins
(define-map admins
  { admin: principal }
  { authorized: bool }
)

;; Initialize contract owner as admin
(map-set admins { admin: CONTRACT-OWNER } { authorized: true })

;; Private Functions

(define-private (is-admin (user principal))
  (default-to false (get authorized (map-get? admins { admin: user })))
)

(define-private (is-pharmacist (user principal))
  (match (map-get? pharmacists { pharmacist-id: user })
    pharmacist-data (get active pharmacist-data)
    false
  )
)

(define-private (is-provider (user principal))
  (match (map-get? providers { provider-id: user })
    provider-data (get active provider-data)
    false
  )
)

(define-private (calculate-percentage (current uint) (threshold uint))
  (if (> threshold u0)
    (/ (* current u100) threshold)
    u0
  )
)

;; Public Functions

;; Admin Management

(define-public (add-admin (new-admin principal))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (ok (map-set admins { admin: new-admin } { authorized: true }))
  )
)

(define-public (remove-admin (admin-to-remove principal))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq admin-to-remove CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
    (ok (map-delete admins { admin: admin-to-remove }))
  )
)

;; Pharmacist Management

(define-public (register-pharmacist (pharmacist principal) (name (string-ascii 100)) (role (string-ascii 50)))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? pharmacists { pharmacist-id: pharmacist })) ERR-ALREADY-EXISTS)
    (ok (map-set pharmacists
      { pharmacist-id: pharmacist }
      {
        name: name,
        role: role,
        active: true,
        shortages-reported: u0,
        registered-at: block-height
      }
    ))
  )
)

(define-public (deactivate-pharmacist (pharmacist principal))
  (let
    (
      (pharmacist-data (unwrap! (map-get? pharmacists { pharmacist-id: pharmacist }) ERR-PROVIDER-NOT-FOUND))
    )
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (ok (map-set pharmacists
      { pharmacist-id: pharmacist }
      (merge pharmacist-data { active: false })
    ))
  )
)

;; Provider Management

(define-public (register-provider (provider principal) (name (string-ascii 100)) (department (string-ascii 50)))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? providers { provider-id: provider })) ERR-ALREADY-EXISTS)
    (ok (map-set providers
      { provider-id: provider }
      {
        name: name,
        department: department,
        active: true,
        notifications-received: u0,
        registered-at: block-height
      }
    ))
  )
)

(define-public (deactivate-provider (provider principal))
  (let
    (
      (provider-data (unwrap! (map-get? providers { provider-id: provider }) ERR-PROVIDER-NOT-FOUND))
    )
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (ok (map-set providers
      { provider-id: provider }
      (merge provider-data { active: false })
    ))
  )
)

;; Drug Management

(define-public (register-drug 
  (drug-name (string-ascii 100))
  (generic-name (string-ascii 100))
  (strength (string-ascii 50))
  (dosage-form (string-ascii 50))
  (reorder-threshold uint)
  (is-critical bool))
  (let
    (
      (new-drug-id (+ (var-get drug-counter) u1))
    )
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (map-set drugs
      { drug-id: new-drug-id }
      {
        drug-name: drug-name,
        generic-name: generic-name,
        strength: strength,
        dosage-form: dosage-form,
        current-quantity: u0,
        reorder-threshold: reorder-threshold,
        is-critical: is-critical,
        registered-at: block-height
      }
    )
    (var-set drug-counter new-drug-id)
    (ok new-drug-id)
  )
)

(define-public (update-drug-quantity (drug-id uint) (new-quantity uint))
  (let
    (
      (drug-data (unwrap! (map-get? drugs { drug-id: drug-id }) ERR-DRUG-NOT-FOUND))
    )
    (asserts! (is-pharmacist tx-sender) ERR-NOT-AUTHORIZED)
    (ok (map-set drugs
      { drug-id: drug-id }
      (merge drug-data { current-quantity: new-quantity })
    ))
  )
)

;; Shortage Management

(define-public (report-shortage
  (drug-id uint)
  (severity uint)
  (quantity-available uint)
  (estimated-duration uint)
  (notes (string-ascii 300)))
  (let
    (
      (new-shortage-id (+ (var-get shortage-counter) u1))
      (drug-data (unwrap! (map-get? drugs { drug-id: drug-id }) ERR-DRUG-NOT-FOUND))
      (pharmacist-data (unwrap! (map-get? pharmacists { pharmacist-id: tx-sender }) ERR-NOT-AUTHORIZED))
    )
    (asserts! (is-pharmacist tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (or (or (is-eq severity SEVERITY-CRITICAL) (is-eq severity SEVERITY-HIGH)) 
                  (or (is-eq severity SEVERITY-MODERATE) (is-eq severity SEVERITY-LOW))) ERR-INVALID-SEVERITY)
    (map-set shortages
      { shortage-id: new-shortage-id }
      {
        drug-id: drug-id,
        severity: severity,
        status: (if (is-eq severity SEVERITY-CRITICAL) STATUS-CRITICAL STATUS-ACTIVE),
        quantity-available: quantity-available,
        estimated-duration: estimated-duration,
        reported-at: block-height,
        resolved-at: none,
        reported-by: tx-sender,
        notes: notes,
        vendor-contacted: false
      }
    )
    (map-set pharmacists
      { pharmacist-id: tx-sender }
      (merge pharmacist-data { shortages-reported: (+ (get shortages-reported pharmacist-data) u1) })
    )
    (var-set shortage-counter new-shortage-id)
    (ok new-shortage-id)
  )
)

(define-public (update-shortage-status (shortage-id uint) (new-status uint))
  (let
    (
      (shortage-data (unwrap! (map-get? shortages { shortage-id: shortage-id }) ERR-SHORTAGE-NOT-FOUND))
    )
    (asserts! (is-pharmacist tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (or (or (is-eq new-status STATUS-ACTIVE) (is-eq new-status STATUS-MONITORING))
                  (or (is-eq new-status STATUS-RESOLVED) (is-eq new-status STATUS-CRITICAL))) ERR-INVALID-STATUS)
    (ok (map-set shortages
      { shortage-id: shortage-id }
      (merge shortage-data 
        { 
          status: new-status,
          resolved-at: (if (is-eq new-status STATUS-RESOLVED) (some block-height) none)
        }
      )
    ))
  )
)

(define-public (mark-vendor-contacted (shortage-id uint))
  (let
    (
      (shortage-data (unwrap! (map-get? shortages { shortage-id: shortage-id }) ERR-SHORTAGE-NOT-FOUND))
    )
    (asserts! (is-pharmacist tx-sender) ERR-NOT-AUTHORIZED)
    (ok (map-set shortages
      { shortage-id: shortage-id }
      (merge shortage-data { vendor-contacted: true })
    ))
  )
)

;; Substitution Management

(define-public (register-substitution
  (shortage-id uint)
  (original-drug-id uint)
  (substitute-drug-id uint)
  (equivalency-ratio uint)
  (clinical-notes (string-ascii 300)))
  (let
    (
      (new-substitution-id (+ (var-get substitution-counter) u1))
      (shortage-data (unwrap! (map-get? shortages { shortage-id: shortage-id }) ERR-SHORTAGE-NOT-FOUND))
      (original-drug (unwrap! (map-get? drugs { drug-id: original-drug-id }) ERR-DRUG-NOT-FOUND))
      (substitute-drug (unwrap! (map-get? drugs { drug-id: substitute-drug-id }) ERR-DRUG-NOT-FOUND))
    )
    (asserts! (is-pharmacist tx-sender) ERR-NOT-AUTHORIZED)
    (map-set substitutions
      { substitution-id: new-substitution-id }
      {
        shortage-id: shortage-id,
        original-drug-id: original-drug-id,
        substitute-drug-id: substitute-drug-id,
        equivalency-ratio: equivalency-ratio,
        approved: false,
        approved-by: none,
        approved-at: none,
        clinical-notes: clinical-notes,
        registered-at: block-height
      }
    )
    (var-set substitution-counter new-substitution-id)
    (ok new-substitution-id)
  )
)

(define-public (approve-substitution (substitution-id uint))
  (let
    (
      (substitution-data (unwrap! (map-get? substitutions { substitution-id: substitution-id }) ERR-SUBSTITUTION-NOT-FOUND))
    )
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (ok (map-set substitutions
      { substitution-id: substitution-id }
      (merge substitution-data
        {
          approved: true,
          approved-by: (some tx-sender),
          approved-at: (some block-height)
        }
      )
    ))
  )
)

;; Provider Notification Management

(define-public (send-notification
  (shortage-id uint)
  (provider-id principal)
  (message (string-ascii 300)))
  (let
    (
      (new-notification-id (+ (var-get notification-counter) u1))
      (shortage-data (unwrap! (map-get? shortages { shortage-id: shortage-id }) ERR-SHORTAGE-NOT-FOUND))
      (provider-data (unwrap! (map-get? providers { provider-id: provider-id }) ERR-PROVIDER-NOT-FOUND))
    )
    (asserts! (is-pharmacist tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (get active provider-data) ERR-NOT-AUTHORIZED)
    (map-set notifications
      { notification-id: new-notification-id }
      {
        shortage-id: shortage-id,
        provider-id: provider-id,
        message: message,
        sent-at: block-height,
        acknowledged: false,
        acknowledged-at: none
      }
    )
    (map-set providers
      { provider-id: provider-id }
      (merge provider-data { notifications-received: (+ (get notifications-received provider-data) u1) })
    )
    (var-set notification-counter new-notification-id)
    (ok new-notification-id)
  )
)

(define-public (acknowledge-notification (notification-id uint))
  (let
    (
      (notification-data (unwrap! (map-get? notifications { notification-id: notification-id }) ERR-SHORTAGE-NOT-FOUND))
    )
    (asserts! (is-provider tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get provider-id notification-data) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (get acknowledged notification-data)) ERR-ALREADY-ACKNOWLEDGED)
    (ok (map-set notifications
      { notification-id: notification-id }
      (merge notification-data
        {
          acknowledged: true,
          acknowledged-at: (some block-height)
        }
      )
    ))
  )
)

;; Read-only Functions

(define-read-only (get-drug (drug-id uint))
  (ok (map-get? drugs { drug-id: drug-id }))
)

(define-read-only (get-shortage (shortage-id uint))
  (ok (map-get? shortages { shortage-id: shortage-id }))
)

(define-read-only (get-substitution (substitution-id uint))
  (ok (map-get? substitutions { substitution-id: substitution-id }))
)

(define-read-only (get-notification (notification-id uint))
  (ok (map-get? notifications { notification-id: notification-id }))
)

(define-read-only (get-provider (provider-id principal))
  (ok (map-get? providers { provider-id: provider-id }))
)

(define-read-only (get-pharmacist (pharmacist-id principal))
  (ok (map-get? pharmacists { pharmacist-id: pharmacist-id }))
)

(define-read-only (is-admin-check (user principal))
  (ok (is-admin user))
)

(define-read-only (is-pharmacist-check (user principal))
  (ok (is-pharmacist user))
)

(define-read-only (is-provider-check (user principal))
  (ok (is-provider user))
)

(define-read-only (get-drug-counter)
  (ok (var-get drug-counter))
)

(define-read-only (get-shortage-counter)
  (ok (var-get shortage-counter))
)

(define-read-only (get-substitution-counter)
  (ok (var-get substitution-counter))
)

(define-read-only (get-notification-counter)
  (ok (var-get notification-counter))
)


;; title: drug-shortage-coordinator
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

