;; MineTrack - Blockchain Mining Supply Tracker
;; Ethical sourcing and transparency for mineral supply chains

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-not-verified (err u105))
(define-constant err-invalid-weight (err u106))
(define-constant err-invalid-transfer (err u107))
(define-constant err-already-certified (err u108))

;; Status types
(define-constant status-mined u1)
(define-constant status-in-transit u2)
(define-constant status-delivered u3)
(define-constant status-certified u4)

;; Data Variables
(define-data-var batch-counter uint u0)
(define-data-var supplier-counter uint u0)
(define-data-var checkpoint-counter uint u0)
(define-data-var certification-counter uint u0)

;; Data Maps

;; Mineral batch storage
(define-map mineral-batches
  { batch-id: uint }
  {
    mineral-type: (string-ascii 50),
    weight: uint,
    origin-location: (string-ascii 100),
    mining-date: uint,
    current-owner: principal,
    status: uint,
    is-certified: bool,
    certification-id: uint,
    created-at: uint
  }
)

;; Supplier registry
(define-map suppliers
  { supplier-id: uint }
  {
    supplier-address: principal,
    name: (string-ascii 100),
    is-verified: bool,
    registration-date: uint,
    total-batches: uint
  }
)

;; Supplier address to ID mapping
(define-map supplier-addresses
  { address: principal }
  { supplier-id: uint }
)

;; Checkpoint tracking
(define-map checkpoints
  { checkpoint-id: uint }
  {
    batch-id: uint,
    location: (string-ascii 100),
    handler: principal,
    status: uint,
    timestamp: uint,
    notes: (string-ascii 200)
  }
)

;; Batch checkpoints (batch-id -> list of checkpoint IDs)
(define-map batch-checkpoint-count
  { batch-id: uint }
  { count: uint }
)

;; Certifications
(define-map certifications
  { certification-id: uint }
  {
    batch-id: uint,
    issuer: principal,
    certification-type: (string-ascii 50),
    issued-date: uint,
    expiry-date: uint,
    is-valid: bool
  }
)

;; Batch ownership history count
(define-map ownership-transfer-count
  { batch-id: uint }
  { count: uint }
)

;; Private Functions

(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-valid-status (status uint))
  (or 
    (is-eq status status-mined)
    (or
      (is-eq status status-in-transit)
      (or
        (is-eq status status-delivered)
        (is-eq status status-certified)
      )
    )
  )
)

;; Public Functions

;; Register a new supplier
(define-public (register-supplier (name (string-ascii 100)))
  (let
    (
      (new-supplier-id (+ (var-get supplier-counter) u1))
      (caller tx-sender)
    )
    ;; Check if supplier already registered
    (asserts! (is-none (map-get? supplier-addresses { address: caller })) err-already-exists)
    
    ;; Create supplier record
    (map-set suppliers
      { supplier-id: new-supplier-id }
      {
        supplier-address: caller,
        name: name,
        is-verified: false,
        registration-date: stacks-block-height,
        total-batches: u0
      }
    )
    
    ;; Map address to supplier ID
    (map-set supplier-addresses
      { address: caller }
      { supplier-id: new-supplier-id }
    )
    
    ;; Increment counter
    (var-set supplier-counter new-supplier-id)
    
    (ok new-supplier-id)
  )
)

;; Verify a supplier (only contract owner)
(define-public (verify-supplier (supplier-id uint))
  (let
    (
      (supplier (unwrap! (map-get? suppliers { supplier-id: supplier-id }) err-not-found))
    )
    (asserts! (is-contract-owner) err-owner-only)
    
    ;; Update verification status
    (map-set suppliers
      { supplier-id: supplier-id }
      (merge supplier { is-verified: true })
    )
    
    (ok true)
  )
)

;; Register a new mineral batch
(define-public (register-batch 
    (mineral-type (string-ascii 50))
    (weight uint)
    (origin-location (string-ascii 100))
    (mining-date uint)
  )
  (let
    (
      (new-batch-id (+ (var-get batch-counter) u1))
      (caller tx-sender)
      (supplier-data (unwrap! (map-get? supplier-addresses { address: caller }) err-not-verified))
      (supplier-id (get supplier-id supplier-data))
      (supplier (unwrap! (map-get? suppliers { supplier-id: supplier-id }) err-not-found))
    )
    ;; Verify supplier is verified
    (asserts! (get is-verified supplier) err-not-verified)
    
    ;; Validate weight
    (asserts! (> weight u0) err-invalid-weight)
    
    ;; Create batch record
    (map-set mineral-batches
      { batch-id: new-batch-id }
      {
        mineral-type: mineral-type,
        weight: weight,
        origin-location: origin-location,
        mining-date: mining-date,
        current-owner: caller,
        status: status-mined,
        is-certified: false,
        certification-id: u0,
        created-at: stacks-block-height
      }
    )
    
    ;; Initialize checkpoint count
    (map-set batch-checkpoint-count
      { batch-id: new-batch-id }
      { count: u0 }
    )
    
    ;; Initialize ownership transfer count
    (map-set ownership-transfer-count
      { batch-id: new-batch-id }
      { count: u0 }
    )
    
    ;; Update supplier batch count
    (map-set suppliers
      { supplier-id: supplier-id }
      (merge supplier { total-batches: (+ (get total-batches supplier) u1) })
    )
    
    ;; Increment counter
    (var-set batch-counter new-batch-id)
    
    (ok new-batch-id)
  )
)

;; Add checkpoint to batch
(define-public (add-checkpoint
    (batch-id uint)
    (location (string-ascii 100))
    (new-status uint)
    (notes (string-ascii 200))
  )
  (let
    (
      (batch (unwrap! (map-get? mineral-batches { batch-id: batch-id }) err-not-found))
      (caller tx-sender)
      (supplier-data (unwrap! (map-get? supplier-addresses { address: caller }) err-not-verified))
      (supplier-id (get supplier-id supplier-data))
      (supplier (unwrap! (map-get? suppliers { supplier-id: supplier-id }) err-not-found))
      (checkpoint-count-data (unwrap! (map-get? batch-checkpoint-count { batch-id: batch-id }) err-not-found))
      (current-count (get count checkpoint-count-data))
      (new-checkpoint-id (+ (var-get checkpoint-counter) u1))
    )
    ;; Verify supplier
    (asserts! (get is-verified supplier) err-not-verified)
    
    ;; Verify status is valid
    (asserts! (is-valid-status new-status) err-invalid-status)
    
    ;; Create checkpoint
    (map-set checkpoints
      { checkpoint-id: new-checkpoint-id }
      {
        batch-id: batch-id,
        location: location,
        handler: caller,
        status: new-status,
        timestamp: stacks-block-height,
        notes: notes
      }
    )
    
    ;; Update checkpoint count
    (map-set batch-checkpoint-count
      { batch-id: batch-id }
      { count: (+ current-count u1) }
    )
    
    ;; Update batch status
    (map-set mineral-batches
      { batch-id: batch-id }
      (merge batch { status: new-status })
    )
    
    ;; Increment counter
    (var-set checkpoint-counter new-checkpoint-id)
    
    (ok new-checkpoint-id)
  )
)

;; Transfer batch ownership
(define-public (transfer-ownership (batch-id uint) (new-owner principal))
  (let
    (
      (batch (unwrap! (map-get? mineral-batches { batch-id: batch-id }) err-not-found))
      (caller tx-sender)
      (transfer-count-data (unwrap! (map-get? ownership-transfer-count { batch-id: batch-id }) err-not-found))
      (current-count (get count transfer-count-data))
      (new-owner-data (unwrap! (map-get? supplier-addresses { address: new-owner }) err-not-verified))
      (new-supplier-id (get supplier-id new-owner-data))
      (new-supplier (unwrap! (map-get? suppliers { supplier-id: new-supplier-id }) err-not-found))
    )
    ;; Verify caller is current owner
    (asserts! (is-eq caller (get current-owner batch)) err-unauthorized)
    
    ;; Verify new owner is verified supplier
    (asserts! (get is-verified new-supplier) err-not-verified)
    
    ;; Verify not transferring to self
    (asserts! (not (is-eq caller new-owner)) err-invalid-transfer)
    
    ;; Update batch owner
    (map-set mineral-batches
      { batch-id: batch-id }
      (merge batch { current-owner: new-owner })
    )
    
    ;; Update transfer count
    (map-set ownership-transfer-count
      { batch-id: batch-id }
      { count: (+ current-count u1) }
    )
    
    (ok true)
  )
)

;; Issue certification for a batch (only contract owner)
(define-public (issue-certification
    (batch-id uint)
    (certification-type (string-ascii 50))
    (expiry-date uint)
  )
  (let
    (
      (batch (unwrap! (map-get? mineral-batches { batch-id: batch-id }) err-not-found))
      (new-cert-id (+ (var-get certification-counter) u1))
    )
    ;; Only contract owner can issue certifications
    (asserts! (is-contract-owner) err-owner-only)
    
    ;; Check if not already certified
    (asserts! (not (get is-certified batch)) err-already-certified)
    
    ;; Create certification
    (map-set certifications
      { certification-id: new-cert-id }
      {
        batch-id: batch-id,
        issuer: tx-sender,
        certification-type: certification-type,
        issued-date: stacks-block-height,
        expiry-date: expiry-date,
        is-valid: true
      }
    )
    
    ;; Update batch certification status
    (map-set mineral-batches
      { batch-id: batch-id }
      (merge batch { 
        is-certified: true,
        certification-id: new-cert-id,
        status: status-certified
      })
    )
    
    ;; Increment counter
    (var-set certification-counter new-cert-id)
    
    (ok new-cert-id)
  )
)

;; Revoke certification (only contract owner)
(define-public (revoke-certification (certification-id uint))
  (let
    (
      (certification (unwrap! (map-get? certifications { certification-id: certification-id }) err-not-found))
      (batch-id (get batch-id certification))
      (batch (unwrap! (map-get? mineral-batches { batch-id: batch-id }) err-not-found))
    )
    ;; Only contract owner can revoke
    (asserts! (is-contract-owner) err-owner-only)
    
    ;; Revoke certification
    (map-set certifications
      { certification-id: certification-id }
      (merge certification { is-valid: false })
    )
    
    ;; Update batch
    (map-set mineral-batches
      { batch-id: batch-id }
      (merge batch { is-certified: false })
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get batch details
(define-read-only (get-batch (batch-id uint))
  (ok (map-get? mineral-batches { batch-id: batch-id }))
)

;; Get supplier details
(define-read-only (get-supplier (supplier-id uint))
  (ok (map-get? suppliers { supplier-id: supplier-id }))
)

;; Get supplier by address
(define-read-only (get-supplier-by-address (address principal))
  (match (map-get? supplier-addresses { address: address })
    supplier-data (ok (map-get? suppliers { supplier-id: (get supplier-id supplier-data) }))
    (ok none)
  )
)

;; Get checkpoint details
(define-read-only (get-checkpoint (checkpoint-id uint))
  (ok (map-get? checkpoints { checkpoint-id: checkpoint-id }))
)

;; Get certification details
(define-read-only (get-certification (certification-id uint))
  (ok (map-get? certifications { certification-id: certification-id }))
)

;; Get batch checkpoint count
(define-read-only (get-batch-checkpoint-count (batch-id uint))
  (ok (map-get? batch-checkpoint-count { batch-id: batch-id }))
)

;; Get batch transfer count
(define-read-only (get-batch-transfer-count (batch-id uint))
  (ok (map-get? ownership-transfer-count { batch-id: batch-id }))
)

;; Get total batches
(define-read-only (get-total-batches)
  (ok (var-get batch-counter))
)

;; Get total suppliers
(define-read-only (get-total-suppliers)
  (ok (var-get supplier-counter))
)

;; Get total checkpoints
(define-read-only (get-total-checkpoints)
  (ok (var-get checkpoint-counter))
)

;; Get total certifications
(define-read-only (get-total-certifications)
  (ok (var-get certification-counter))
)

;; Check if supplier is verified
(define-read-only (is-supplier-verified (supplier-id uint))
  (match (map-get? suppliers { supplier-id: supplier-id })
    supplier (ok (get is-verified supplier))
    err-not-found
  )
)

;; Check if batch is certified
(define-read-only (is-batch-certified (batch-id uint))
  (match (map-get? mineral-batches { batch-id: batch-id })
    batch (ok (get is-certified batch))
    err-not-found
  )
)

;; title: minetrack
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

