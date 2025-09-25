;; Atomic Construction Verifier Contract
;; Verifies successful atomic-scale manufacturing and quality control

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-verification (err u203))
(define-constant err-already-verified (err u204))
(define-constant err-insufficient-stake (err u205))
(define-constant err-verification-expired (err u206))
(define-constant err-invalid-quality-score (err u207))

;; Verification status constants
(define-constant status-pending "pending")
(define-constant status-verified "verified")
(define-constant status-failed "failed")
(define-constant status-disputed "disputed")

;; Quality thresholds
(define-constant min-quality-threshold u70)
(define-constant excellent-quality-threshold u95)
(define-constant verification-stake-amount u1000)
(define-constant dispute-window-blocks u1440) ;; ~24 hours

;; Data Variables
(define-data-var next-verification-id uint u1)
(define-data-var next-certificate-id uint u1)
(define-data-var total-verifications uint u0)
(define-data-var total-certificates uint u0)
(define-data-var verification-fee uint u100)

;; Data Maps
(define-map construction-verifications
  { verification-id: uint }
  {
    requester: principal,
    verifier: (optional principal),
    construction-data: (string-ascii 500),
    atomic-specifications: (string-ascii 300),
    verification-method: (string-ascii 100),
    quality-score: (optional uint),
    status: (string-ascii 20),
    created-at: uint,
    verified-at: (optional uint),
    expiry-block: uint,
    stake-amount: uint,
    verification-hash: (optional (buff 32))
  }
)

(define-map quality-certificates
  { certificate-id: uint }
  {
    verification-id: uint,
    issuer: principal,
    construction-type: (string-ascii 100),
    quality-grade: (string-ascii 20),
    atomic-precision: uint,
    molecular-integrity: uint,
    structural-stability: uint,
    certification-standard: (string-ascii 50),
    issued-at: uint,
    valid-until: uint,
    is-revoked: bool
  }
)

(define-map authorized-verifiers
  { verifier: principal }
  {
    is-authorized: bool,
    specialization: (string-ascii 100),
    reputation-score: uint,
    total-verifications: uint,
    successful-verifications: uint,
    stake-locked: uint
  }
)

(define-map verification-disputes
  { verification-id: uint, disputer: principal }
  {
    dispute-reason: (string-ascii 200),
    evidence-hash: (buff 32),
    disputed-at: uint,
    resolution-status: (string-ascii 20),
    resolved-at: (optional uint)
  }
)

(define-map verifier-stakes
  { verifier: principal }
  { staked-amount: uint }
)

(define-map construction-metadata
  { verification-id: uint }
  {
    dimensions: (string-ascii 100),
    material-composition: (string-ascii 200),
    manufacturing-method: (string-ascii 100),
    precision-measurements: (string-ascii 150),
    environmental-conditions: (string-ascii 100)
  }
)

;; Private Functions
(define-private (is-authorized-verifier (verifier principal))
  (default-to false (get is-authorized (map-get? authorized-verifiers { verifier: verifier })))
)

(define-private (calculate-quality-grade (score uint))
  (if (>= score excellent-quality-threshold)
    "Excellent"
    (if (>= score u85)
      "Good"
      (if (>= score min-quality-threshold)
        "Acceptable"
        "Failed"
      )
    )
  )
)

(define-private (update-verifier-stats (verifier principal) (successful bool))
  (match (map-get? authorized-verifiers { verifier: verifier })
    verifier-data
    (let
      (
        (total-verifs (get total-verifications verifier-data))
        (successful-verifs (get successful-verifications verifier-data))
        (new-total (+ total-verifs u1))
        (new-successful (if successful (+ successful-verifs u1) successful-verifs))
        (new-reputation (/ (* new-successful u100) new-total))
      )
      (map-set authorized-verifiers
        { verifier: verifier }
        (merge verifier-data {
          total-verifications: new-total,
          successful-verifications: new-successful,
          reputation-score: new-reputation
        })
      )
      true
    )
    false
  )
)

(define-private (is-verification-expired (verification-id uint))
  (match (map-get? construction-verifications { verification-id: verification-id })
    verification-data (> stacks-block-height (get expiry-block verification-data))
    true
  )
)

;; Public Functions

;; Register as an authorized verifier
(define-public (register-verifier (specialization (string-ascii 100)) (stake-amount uint))
  (begin
    (asserts! (>= stake-amount verification-stake-amount) err-insufficient-stake)
    (map-set authorized-verifiers
      { verifier: tx-sender }
      {
        is-authorized: true,
        specialization: specialization,
        reputation-score: u100,
        total-verifications: u0,
        successful-verifications: u0,
        stake-locked: stake-amount
      }
    )
    (map-set verifier-stakes
      { verifier: tx-sender }
      { staked-amount: stake-amount }
    )
    (ok true)
  )
)

;; Submit construction for verification
(define-public (submit-verification (construction-data (string-ascii 500)) 
                                  (atomic-specs (string-ascii 300))
                                  (verification-method (string-ascii 100))
                                  (expiry-blocks uint))
  (let
    (
      (verification-id (var-get next-verification-id))
      (fee (var-get verification-fee))
    )
    (asserts! (> expiry-blocks u0) err-invalid-verification)
    
    (map-set construction-verifications
      { verification-id: verification-id }
      {
        requester: tx-sender,
        verifier: none,
        construction-data: construction-data,
        atomic-specifications: atomic-specs,
        verification-method: verification-method,
        quality-score: none,
        status: status-pending,
        created-at: stacks-block-height,
        verified-at: none,
        expiry-block: (+ stacks-block-height expiry-blocks),
        stake-amount: fee,
        verification-hash: none
      }
    )
    
    (var-set next-verification-id (+ verification-id u1))
    (var-set total-verifications (+ (var-get total-verifications) u1))
    (ok verification-id)
  )
)

;; Perform verification (authorized verifiers only)
(define-public (perform-verification (verification-id uint) 
                                   (quality-score uint)
                                   (verification-hash (buff 32))
                                   (metadata-dims (string-ascii 100))
                                   (metadata-composition (string-ascii 200))
                                   (metadata-method (string-ascii 100))
                                   (precision-measurements (string-ascii 150))
                                   (env-conditions (string-ascii 100)))
  (match (map-get? construction-verifications { verification-id: verification-id })
    verification-data
    (begin
      (asserts! (is-authorized-verifier tx-sender) err-unauthorized)
      (asserts! (is-eq (get status verification-data) status-pending) err-already-verified)
      (asserts! (not (is-verification-expired verification-id)) err-verification-expired)
      (asserts! (and (<= quality-score u100) (>= quality-score u1)) err-invalid-quality-score)
      (asserts! (is-none (get verifier verification-data)) err-already-verified)
      
      ;; Update verification status
      (let
        (
          (new-status (if (>= quality-score min-quality-threshold) status-verified status-failed))
        )
        (map-set construction-verifications
          { verification-id: verification-id }
          (merge verification-data {
            verifier: (some tx-sender),
            quality-score: (some quality-score),
            status: new-status,
            verified-at: (some stacks-block-height),
            verification-hash: (some verification-hash)
          })
        )
        
        ;; Store construction metadata
        (map-set construction-metadata
          { verification-id: verification-id }
          {
            dimensions: metadata-dims,
            material-composition: metadata-composition,
            manufacturing-method: metadata-method,
            precision-measurements: precision-measurements,
            environmental-conditions: env-conditions
          }
        )
        
        ;; Update verifier statistics
        (update-verifier-stats tx-sender (is-eq new-status status-verified))
        
        (ok new-status)
      )
    )
    err-not-found
  )
)

;; Issue quality certificate
(define-public (issue-certificate (verification-id uint)
                                 (construction-type (string-ascii 100))
                                 (atomic-precision uint)
                                 (molecular-integrity uint)
                                 (structural-stability uint)
                                 (certification-standard (string-ascii 50))
                                 (validity-blocks uint))
  (match (map-get? construction-verifications { verification-id: verification-id })
    verification-data
    (begin
      (asserts! (is-authorized-verifier tx-sender) err-unauthorized)
      (asserts! (is-eq (get status verification-data) status-verified) err-invalid-verification)
      (asserts! (is-some (get quality-score verification-data)) err-invalid-verification)
      
      (let
        (
          (certificate-id (var-get next-certificate-id))
          (quality-score (unwrap-panic (get quality-score verification-data)))
          (quality-grade (calculate-quality-grade quality-score))
        )
        (map-set quality-certificates
          { certificate-id: certificate-id }
          {
            verification-id: verification-id,
            issuer: tx-sender,
            construction-type: construction-type,
            quality-grade: quality-grade,
            atomic-precision: atomic-precision,
            molecular-integrity: molecular-integrity,
            structural-stability: structural-stability,
            certification-standard: certification-standard,
            issued-at: stacks-block-height,
            valid-until: (+ stacks-block-height validity-blocks),
            is-revoked: false
          }
        )
        
        (var-set next-certificate-id (+ certificate-id u1))
        (var-set total-certificates (+ (var-get total-certificates) u1))
        (ok certificate-id)
      )
    )
    err-not-found
  )
)

;; Dispute a verification
(define-public (dispute-verification (verification-id uint)
                                   (dispute-reason (string-ascii 200))
                                   (evidence-hash (buff 32)))
  (match (map-get? construction-verifications { verification-id: verification-id })
    verification-data
    (begin
      (asserts! (is-some (get verified-at verification-data)) err-invalid-verification)
      (asserts! (< (- stacks-block-height (unwrap-panic (get verified-at verification-data))) dispute-window-blocks) err-verification-expired)
      
      (map-set verification-disputes
        { verification-id: verification-id, disputer: tx-sender }
        {
          dispute-reason: dispute-reason,
          evidence-hash: evidence-hash,
          disputed-at: stacks-block-height,
          resolution-status: "pending",
          resolved-at: none
        }
      )
      
      ;; Update verification status to disputed
      (map-set construction-verifications
        { verification-id: verification-id }
        (merge verification-data { status: status-disputed })
      )
      
      (ok true)
    )
    err-not-found
  )
)

;; Revoke a certificate
(define-public (revoke-certificate (certificate-id uint) (reason (string-ascii 200)))
  (match (map-get? quality-certificates { certificate-id: certificate-id })
    certificate-data
    (begin
      (asserts! (or (is-eq tx-sender (get issuer certificate-data))
                    (is-eq tx-sender contract-owner)) err-unauthorized)
      (asserts! (not (get is-revoked certificate-data)) err-already-verified)
      
      (map-set quality-certificates
        { certificate-id: certificate-id }
        (merge certificate-data { is-revoked: true })
      )
      
      (ok true)
    )
    err-not-found
  )
)

;; Read-only Functions

;; Get verification details
(define-read-only (get-verification (verification-id uint))
  (map-get? construction-verifications { verification-id: verification-id })
)

;; Get certificate details
(define-read-only (get-certificate (certificate-id uint))
  (map-get? quality-certificates { certificate-id: certificate-id })
)

;; Get verifier information
(define-read-only (get-verifier-info (verifier principal))
  (map-get? authorized-verifiers { verifier: verifier })
)

;; Get construction metadata
(define-read-only (get-construction-metadata (verification-id uint))
  (map-get? construction-metadata { verification-id: verification-id })
)

;; Check if certificate is valid
(define-read-only (is-certificate-valid (certificate-id uint))
  (match (map-get? quality-certificates { certificate-id: certificate-id })
    certificate-data
    (and 
      (not (get is-revoked certificate-data))
      (> (get valid-until certificate-data) stacks-block-height)
    )
    false
  )
)

;; Get dispute information
(define-read-only (get-dispute (verification-id uint) (disputer principal))
  (map-get? verification-disputes { verification-id: verification-id, disputer: disputer })
)

;; Get total verifications count
(define-read-only (get-total-verifications)
  (var-get total-verifications)
)

;; Get total certificates count
(define-read-only (get-total-certificates)
  (var-get total-certificates)
)

;; Get verification fee
(define-read-only (get-verification-fee)
  (var-get verification-fee)
)

;; Check verifier authorization
(define-read-only (check-verifier-authorization (verifier principal))
  (is-authorized-verifier verifier)
)

