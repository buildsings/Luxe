;; Luxe - High-end Product Authentication Layer
;; Serial-level verification that separates genuine luxury from convincing fakes
;; Each product is registered with a unique serial number and tracked through ownership

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER            (err u100))
(define-constant ERR-NOT-AUTHORIZED       (err u101))
(define-constant ERR-ALREADY-REGISTERED   (err u102))
(define-constant ERR-NOT-FOUND            (err u103))
(define-constant ERR-ALREADY-VERIFIED     (err u104))
(define-constant ERR-SERIAL-INVALID       (err u105))
(define-constant ERR-BRAND-NOT-FOUND      (err u106))
(define-constant ERR-BRAND-INACTIVE       (err u107))
(define-constant ERR-PRODUCT-STOLEN       (err u108))
(define-constant ERR-TRANSFER-PENDING     (err u109))
(define-constant ERR-NO-PENDING-TRANSFER  (err u110))
(define-constant ERR-WRONG-RECIPIENT      (err u111))
(define-constant ERR-SELF-TRANSFER        (err u112))
(define-constant ERR-ALREADY-REPORTED     (err u113))

;; Product status codes
(define-constant STATUS-ACTIVE    u1)
(define-constant STATUS-STOLEN    u2)
(define-constant STATUS-RECALLED  u3)
(define-constant STATUS-DESTROYED u4)

;; ============================================================
;; DATA MAPS AND VARS
;; ============================================================

;; Total products registered across all brands
(define-data-var total-products uint u0)

;; Total number of registered brands
(define-data-var total-brands uint u0)

;; Authorized verifiers (third-party authenticators, resellers, etc.)
(define-map verifiers
  { address: principal }
  {
    name:       (string-ascii 64),
    active:     bool,
    added-at:   uint,
    added-by:   principal
  }
)

;; Brand registry - luxury houses that can mint product authenticity records
(define-map brands
  { brand-id: uint }
  {
    name:          (string-ascii 64),
    owner:         principal,
    active:        bool,
    registered-at: uint,
    product-count: uint
  }
)

;; Reverse lookup: brand owner -> brand-id
(define-map brand-by-owner
  { owner: principal }
  { brand-id: uint }
)

;; Core product record keyed by serial hash.
;; serial-hash = sha256(brand-id || serial-number) computed off-chain.
;; Only the 32-byte hash is committed on-chain to protect trade secrets.
(define-map products
  { serial-hash: (buff 32) }
  {
    brand-id:         uint,
    product-name:     (string-ascii 128),
    category:         (string-ascii 64),
    model-number:     (string-ascii 64),
    manufacture-year: uint,
    owner:            principal,
    status:           uint,
    registered-at:    uint,
    registered-by:    principal,
    last-verified-at: uint,
    last-verified-by: principal,
    transfer-count:   uint
  }
)

;; Pending ownership transfers (two-step: propose -> accept)
(define-map pending-transfers
  { serial-hash: (buff 32) }
  {
    from:         principal,
    to:           principal,
    initiated-at: uint
  }
)

;; Verification log - immutable audit trail per product
(define-map verification-log
  { serial-hash: (buff 32), log-index: uint }
  {
    verifier:    principal,
    verified-at: uint,
    note:        (string-ascii 256)
  }
)

;; Per-product verification count (used as log-index)
(define-map verification-count
  { serial-hash: (buff 32) }
  { count: uint }
)

;; Theft / counterfeit reports
(define-map theft-reports
  { serial-hash: (buff 32), report-index: uint }
  {
    reported-by:  principal,
    reported-at:  uint,
    description:  (string-ascii 256)
  }
)

(define-map theft-report-count
  { serial-hash: (buff 32) }
  { count: uint }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-active-verifier (address principal))
  (match (map-get? verifiers { address: address })
    v (get active v)
    false
  )
)

(define-private (is-brand-owner (brand-id uint))
  (match (map-get? brands { brand-id: brand-id })
    b (is-eq tx-sender (get owner b))
    false
  )
)

(define-private (is-product-owner (serial-hash (buff 32)))
  (match (map-get? products { serial-hash: serial-hash })
    p (is-eq tx-sender (get owner p))
    false
  )
)

(define-private (get-verification-index (serial-hash (buff 32)))
  (default-to u0
    (get count (map-get? verification-count { serial-hash: serial-hash }))
  )
)

(define-private (get-theft-report-index (serial-hash (buff 32)))
  (default-to u0
    (get count (map-get? theft-report-count { serial-hash: serial-hash }))
  )
)

;; ============================================================
;; ADMIN - VERIFIER MANAGEMENT
;; ============================================================

;; Add an authorized verifier (contract owner only)
(define-public (add-verifier (address principal) (name (string-ascii 64)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (asserts! (is-none (map-get? verifiers { address: address })) ERR-ALREADY-REGISTERED)
    (map-set verifiers
      { address: address }
      {
        name:     name,
        active:   true,
        added-at: stacks-block-height,
        added-by: tx-sender
      }
    )
    (ok true)
  )
)

;; Deactivate a verifier
(define-public (deactivate-verifier (address principal))
  (let ((v (unwrap! (map-get? verifiers { address: address }) ERR-NOT-FOUND)))
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (map-set verifiers
      { address: address }
      (merge v { active: false })
    )
    (ok true)
  )
)

;; Reactivate a verifier
(define-public (reactivate-verifier (address principal))
  (let ((v (unwrap! (map-get? verifiers { address: address }) ERR-NOT-FOUND)))
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (map-set verifiers
      { address: address }
      (merge v { active: true })
    )
    (ok true)
  )
)

;; ============================================================
;; BRAND MANAGEMENT
;; ============================================================

;; Register a new luxury brand (contract owner approves registrations)
(define-public (register-brand (name (string-ascii 64)) (brand-owner principal))
  (let ((brand-id (+ (var-get total-brands) u1)))
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (asserts! (is-none (map-get? brand-by-owner { owner: brand-owner })) ERR-ALREADY-REGISTERED)
    (map-set brands
      { brand-id: brand-id }
      {
        name:          name,
        owner:         brand-owner,
        active:        true,
        registered-at: stacks-block-height,
        product-count: u0
      }
    )
    (map-set brand-by-owner { owner: brand-owner } { brand-id: brand-id })
    (var-set total-brands brand-id)
    (ok brand-id)
  )
)

;; Transfer brand ownership (current brand owner only)
(define-public (transfer-brand-ownership (brand-id uint) (new-owner principal))
  (let ((brand (unwrap! (map-get? brands { brand-id: brand-id }) ERR-BRAND-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get owner brand)) ERR-NOT-AUTHORIZED)
    (asserts! (get active brand) ERR-BRAND-INACTIVE)
    (asserts! (not (is-eq new-owner tx-sender)) ERR-SELF-TRANSFER)
    ;; Remove old owner reverse-lookup
    (map-delete brand-by-owner { owner: tx-sender })
    ;; Update brand record
    (map-set brands
      { brand-id: brand-id }
      (merge brand { owner: new-owner })
    )
    ;; Add new owner reverse-lookup
    (map-set brand-by-owner { owner: new-owner } { brand-id: brand-id })
    (ok true)
  )
)

;; Deactivate a brand (contract owner only - e.g., fraud or legal order)
(define-public (deactivate-brand (brand-id uint))
  (let ((brand (unwrap! (map-get? brands { brand-id: brand-id }) ERR-BRAND-NOT-FOUND)))
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (map-set brands { brand-id: brand-id } (merge brand { active: false }))
    (ok true)
  )
)

;; ============================================================
;; PRODUCT REGISTRATION
;; ============================================================

;; Register a new product authenticity record.
;; Only the brand owner (or contract owner) may call this.
;; serial-hash: sha256(brand-id || serial-number) computed off-chain.
(define-public (register-product
    (serial-hash      (buff 32))
    (brand-id         uint)
    (product-name     (string-ascii 128))
    (category         (string-ascii 64))
    (model-number     (string-ascii 64))
    (manufacture-year uint)
    (initial-owner    principal)
  )
  (let (
    (brand (unwrap! (map-get? brands { brand-id: brand-id }) ERR-BRAND-NOT-FOUND))
  )
    (asserts! (get active brand) ERR-BRAND-INACTIVE)
    (asserts! (or (is-brand-owner brand-id) (is-contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? products { serial-hash: serial-hash })) ERR-ALREADY-REGISTERED)
    ;; Persist product record
    (map-set products
      { serial-hash: serial-hash }
      {
        brand-id:         brand-id,
        product-name:     product-name,
        category:         category,
        model-number:     model-number,
        manufacture-year: manufacture-year,
        owner:            initial-owner,
        status:           STATUS-ACTIVE,
        registered-at:    stacks-block-height,
        registered-by:    tx-sender,
        last-verified-at: stacks-block-height,
        last-verified-by: tx-sender,
        transfer-count:   u0
      }
    )
    ;; Update brand product count
    (map-set brands
      { brand-id: brand-id }
      (merge brand { product-count: (+ (get product-count brand) u1) })
    )
    ;; Update global counter
    (var-set total-products (+ (var-get total-products) u1))
    (ok serial-hash)
  )
)

;; ============================================================
;; PRODUCT VERIFICATION
;; ============================================================

;; Verify a product authenticity (authorized verifiers, brand owners, or contract owner)
(define-public (verify-product
    (serial-hash (buff 32))
    (note        (string-ascii 256))
  )
  (let (
    (product (unwrap! (map-get? products { serial-hash: serial-hash }) ERR-NOT-FOUND))
    (log-idx (get-verification-index serial-hash))
  )
    (asserts!
      (or
        (is-active-verifier tx-sender)
        (is-brand-owner (get brand-id product))
        (is-contract-owner)
      )
      ERR-NOT-AUTHORIZED
    )
    (asserts! (not (is-eq (get status product) STATUS-DESTROYED)) ERR-NOT-FOUND)
    ;; Write verification log entry
    (map-set verification-log
      { serial-hash: serial-hash, log-index: log-idx }
      {
        verifier:    tx-sender,
        verified-at: stacks-block-height,
        note:        note
      }
    )
    ;; Increment log counter
    (map-set verification-count
      { serial-hash: serial-hash }
      { count: (+ log-idx u1) }
    )
    ;; Update product last-verified fields
    (map-set products
      { serial-hash: serial-hash }
      (merge product {
        last-verified-at: stacks-block-height,
        last-verified-by: tx-sender
      })
    )
    (ok log-idx)
  )
)

;; ============================================================
;; OWNERSHIP TRANSFER (TWO-STEP)
;; ============================================================

;; Step 1: Current owner proposes a transfer to a new owner
(define-public (propose-transfer
    (serial-hash (buff 32))
    (recipient   principal)
  )
  (let ((product (unwrap! (map-get? products { serial-hash: serial-hash }) ERR-NOT-FOUND)))
    (asserts! (is-product-owner serial-hash) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status product) STATUS-ACTIVE) ERR-PRODUCT-STOLEN)
    (asserts! (not (is-eq recipient tx-sender)) ERR-SELF-TRANSFER)
    (asserts! (is-none (map-get? pending-transfers { serial-hash: serial-hash })) ERR-TRANSFER-PENDING)
    (map-set pending-transfers
      { serial-hash: serial-hash }
      {
        from:         tx-sender,
        to:           recipient,
        initiated-at: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Step 2: Proposed recipient accepts the transfer
(define-public (accept-transfer (serial-hash (buff 32)))
  (let (
    (transfer (unwrap! (map-get? pending-transfers { serial-hash: serial-hash }) ERR-NO-PENDING-TRANSFER))
    (product  (unwrap! (map-get? products { serial-hash: serial-hash }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get to transfer)) ERR-WRONG-RECIPIENT)
    (asserts! (is-eq (get status product) STATUS-ACTIVE) ERR-PRODUCT-STOLEN)
    ;; Update ownership
    (map-set products
      { serial-hash: serial-hash }
      (merge product {
        owner:          tx-sender,
        transfer-count: (+ (get transfer-count product) u1)
      })
    )
    ;; Clear pending transfer
    (map-delete pending-transfers { serial-hash: serial-hash })
    (ok true)
  )
)

;; Cancel a pending transfer (only the proposing owner can cancel)
(define-public (cancel-transfer (serial-hash (buff 32)))
  (let ((transfer (unwrap! (map-get? pending-transfers { serial-hash: serial-hash }) ERR-NO-PENDING-TRANSFER)))
    (asserts! (is-eq tx-sender (get from transfer)) ERR-NOT-AUTHORIZED)
    (map-delete pending-transfers { serial-hash: serial-hash })
    (ok true)
  )
)

;; ============================================================
;; THEFT & COUNTERFEIT REPORTING
;; ============================================================

;; Report a product as stolen or suspected counterfeit
(define-public (report-stolen
    (serial-hash (buff 32))
    (description (string-ascii 256))
  )
  (let (
    (product    (unwrap! (map-get? products { serial-hash: serial-hash }) ERR-NOT-FOUND))
    (report-idx (get-theft-report-index serial-hash))
  )
    ;; Owner, brand owner, authorized verifier, or contract owner may report
    (asserts!
      (or
        (is-product-owner serial-hash)
        (is-brand-owner (get brand-id product))
        (is-active-verifier tx-sender)
        (is-contract-owner)
      )
      ERR-NOT-AUTHORIZED
    )
    ;; Write theft report entry
    (map-set theft-reports
      { serial-hash: serial-hash, report-index: report-idx }
      {
        reported-by:  tx-sender,
        reported-at:  stacks-block-height,
        description:  description
      }
    )
    (map-set theft-report-count
      { serial-hash: serial-hash }
      { count: (+ report-idx u1) }
    )
    ;; Flag product as stolen
    (map-set products
      { serial-hash: serial-hash }
      (merge product { status: STATUS-STOLEN })
    )
    ;; Cancel any pending transfer
    (map-delete pending-transfers { serial-hash: serial-hash })
    (ok report-idx)
  )
)

;; Clear stolen status after a product is recovered (brand owner or contract owner)
(define-public (mark-recovered (serial-hash (buff 32)))
  (let ((product (unwrap! (map-get? products { serial-hash: serial-hash }) ERR-NOT-FOUND)))
    (asserts!
      (or (is-brand-owner (get brand-id product)) (is-contract-owner))
      ERR-NOT-AUTHORIZED
    )
    (asserts! (is-eq (get status product) STATUS-STOLEN) ERR-NOT-FOUND)
    (map-set products
      { serial-hash: serial-hash }
      (merge product { status: STATUS-ACTIVE })
    )
    (ok true)
  )
)

;; Issue a product recall (brand owner or contract owner)
(define-public (recall-product (serial-hash (buff 32)))
  (let ((product (unwrap! (map-get? products { serial-hash: serial-hash }) ERR-NOT-FOUND)))
    (asserts!
      (or (is-brand-owner (get brand-id product)) (is-contract-owner))
      ERR-NOT-AUTHORIZED
    )
    (map-set products
      { serial-hash: serial-hash }
      (merge product { status: STATUS-RECALLED })
    )
    (map-delete pending-transfers { serial-hash: serial-hash })
    (ok true)
  )
)

;; Mark a product as destroyed (brand owner or contract owner)
(define-public (destroy-product (serial-hash (buff 32)))
  (let ((product (unwrap! (map-get? products { serial-hash: serial-hash }) ERR-NOT-FOUND)))
    (asserts!
      (or (is-brand-owner (get brand-id product)) (is-contract-owner))
      ERR-NOT-AUTHORIZED
    )
    (map-set products
      { serial-hash: serial-hash }
      (merge product { status: STATUS-DESTROYED })
    )
    (map-delete pending-transfers { serial-hash: serial-hash })
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY QUERIES
;; ============================================================

;; Retrieve full product record
(define-read-only (get-product (serial-hash (buff 32)))
  (map-get? products { serial-hash: serial-hash })
)

;; Check whether a serial hash corresponds to a genuine, active product
(define-read-only (is-authentic (serial-hash (buff 32)))
  (match (map-get? products { serial-hash: serial-hash })
    product (is-eq (get status product) STATUS-ACTIVE)
    false
  )
)

;; Get the current owner of a product
(define-read-only (get-owner (serial-hash (buff 32)))
  (match (map-get? products { serial-hash: serial-hash })
    product (some (get owner product))
    none
  )
)

;; Get product status as a human-readable label
(define-read-only (get-status-label (serial-hash (buff 32)))
  (match (map-get? products { serial-hash: serial-hash })
    product
      (let ((s (get status product)))
        (if (is-eq s STATUS-ACTIVE)     (ok "active")
        (if (is-eq s STATUS-STOLEN)     (ok "stolen")
        (if (is-eq s STATUS-RECALLED)   (ok "recalled")
        (if (is-eq s STATUS-DESTROYED)  (ok "destroyed")
        (ok "unknown")))))
      )
    ERR-NOT-FOUND
  )
)

;; Get a specific verification log entry
(define-read-only (get-verification-entry (serial-hash (buff 32)) (log-index uint))
  (map-get? verification-log { serial-hash: serial-hash, log-index: log-index })
)

;; Get total verification count for a product
(define-read-only (get-verification-total (serial-hash (buff 32)))
  (default-to u0 (get count (map-get? verification-count { serial-hash: serial-hash })))
)

;; Get a specific theft report entry
(define-read-only (get-theft-report (serial-hash (buff 32)) (report-index uint))
  (map-get? theft-reports { serial-hash: serial-hash, report-index: report-index })
)

;; Get total theft report count for a product
(define-read-only (get-theft-report-total (serial-hash (buff 32)))
  (default-to u0 (get count (map-get? theft-report-count { serial-hash: serial-hash })))
)

;; Get pending transfer for a product
(define-read-only (get-pending-transfer (serial-hash (buff 32)))
  (map-get? pending-transfers { serial-hash: serial-hash })
)

;; Get brand info by brand-id
(define-read-only (get-brand (brand-id uint))
  (map-get? brands { brand-id: brand-id })
)

;; Get brand-id for a given brand owner address
(define-read-only (get-brand-id-by-owner (owner principal))
  (map-get? brand-by-owner { owner: owner })
)

;; Get verifier info
(define-read-only (get-verifier (address principal))
  (map-get? verifiers { address: address })
)

;; Global registry stats
(define-read-only (get-total-products)
  (var-get total-products)
)

(define-read-only (get-total-brands)
  (var-get total-brands)
)

;; Check if a given address is an active verifier
(define-read-only (is-verifier-active (address principal))
  (is-active-verifier address)
)
