;; Molecular Printer Scheduler Contract
;; Coordinates access to molecular assemblers and precision manufacturing tools

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-printer-busy (err u103))
(define-constant err-insufficient-funds (err u104))
(define-constant err-invalid-duration (err u105))
(define-constant err-job-not-found (err u106))

;; Data Variables
(define-data-var next-printer-id uint u1)
(define-data-var next-job-id uint u1)
(define-data-var total-printers uint u0)
(define-data-var active-jobs uint u0)

;; Data Maps
(define-map printers
  { printer-id: uint }
  {
    owner: principal,
    name: (string-ascii 50),
    precision-level: uint,
    hourly-rate: uint,
    is-active: bool,
    current-job: (optional uint),
    total-jobs-completed: uint,
    reputation-score: uint
  }
)

(define-map printer-schedule
  { printer-id: uint, slot: uint }
  {
    job-id: uint,
    start-block: uint,
    end-block: uint
  }
)

(define-map manufacturing-jobs
  { job-id: uint }
  {
    requester: principal,
    printer-id: uint,
    material-specification: (string-ascii 200),
    estimated-duration: uint,
    payment-amount: uint,
    status: (string-ascii 20),
    created-at: uint,
    started-at: (optional uint),
    completed-at: (optional uint),
    quality-rating: (optional uint)
  }
)

(define-map user-balances
  { user: principal }
  { balance: uint }
)

(define-map printer-operators
  { printer-id: uint, operator: principal }
  { authorized: bool }
)

;; Private Functions
(define-private (is-printer-owner (printer-id uint) (user principal))
  (match (map-get? printers { printer-id: printer-id })
    printer-data (is-eq (get owner printer-data) user)
    false
  )
)

(define-private (is-authorized-operator (printer-id uint) (user principal))
  (or 
    (is-printer-owner printer-id user)
    (default-to false (get authorized (map-get? printer-operators { printer-id: printer-id, operator: user })))
  )
)

(define-private (calculate-job-cost (printer-id uint) (duration uint))
  (match (map-get? printers { printer-id: printer-id })
    printer-data (* (get hourly-rate printer-data) duration)
    u0
  )
)

(define-private (update-printer-reputation (printer-id uint) (quality-rating uint))
  (let 
    (
      (current-data (unwrap-panic (map-get? printers { printer-id: printer-id })))
      (current-score (get reputation-score current-data))
      (completed-jobs (get total-jobs-completed current-data))
      (new-score (/ (+ (* current-score completed-jobs) quality-rating) (+ completed-jobs u1)))
    )
    (map-set printers
      { printer-id: printer-id }
      (merge current-data {
        reputation-score: new-score,
        total-jobs-completed: (+ completed-jobs u1)
      })
    )
  )
)

;; Public Functions

;; Register a new molecular printer
(define-public (register-printer (name (string-ascii 50)) (precision-level uint) (hourly-rate uint))
  (let
    (
      (printer-id (var-get next-printer-id))
    )
    (map-set printers
      { printer-id: printer-id }
      {
        owner: tx-sender,
        name: name,
        precision-level: precision-level,
        hourly-rate: hourly-rate,
        is-active: true,
        current-job: none,
        total-jobs-completed: u0,
        reputation-score: u100
      }
    )
    (var-set next-printer-id (+ printer-id u1))
    (var-set total-printers (+ (var-get total-printers) u1))
    (ok printer-id)
  )
)

;; Request a manufacturing job
(define-public (request-job (printer-id uint) (material-spec (string-ascii 200)) (duration uint) (payment uint))
  (let
    (
      (job-id (var-get next-job-id))
      (required-cost (calculate-job-cost printer-id duration))
      (user-balance (default-to u0 (get balance (map-get? user-balances { user: tx-sender }))))
    )
    (asserts! (> duration u0) err-invalid-duration)
    (asserts! (>= payment required-cost) err-insufficient-funds)
    (asserts! (>= user-balance payment) err-insufficient-funds)
    (asserts! (is-some (map-get? printers { printer-id: printer-id })) err-not-found)
    
    ;; Check if printer is available
    (match (map-get? printers { printer-id: printer-id })
      printer-data 
      (begin
        (asserts! (get is-active printer-data) err-printer-busy)
        (asserts! (is-none (get current-job printer-data)) err-printer-busy)
        
        ;; Create the job
        (map-set manufacturing-jobs
          { job-id: job-id }
          {
            requester: tx-sender,
            printer-id: printer-id,
            material-specification: material-spec,
            estimated-duration: duration,
            payment-amount: payment,
            status: "pending",
            created-at: stacks-block-height,
            started-at: none,
            completed-at: none,
            quality-rating: none
          }
        )
        
        ;; Deduct payment from user balance
        (map-set user-balances
          { user: tx-sender }
          { balance: (- user-balance payment) }
        )
        
        (var-set next-job-id (+ job-id u1))
        (var-set active-jobs (+ (var-get active-jobs) u1))
        (ok job-id)
      )
      err-not-found
    )
  )
)

;; Start a manufacturing job (only authorized operators)
(define-public (start-job (job-id uint))
  (match (map-get? manufacturing-jobs { job-id: job-id })
    job-data
    (begin
      (asserts! (is-authorized-operator (get printer-id job-data) tx-sender) err-unauthorized)
      (asserts! (is-eq (get status job-data) "pending") err-unauthorized)
      
      ;; Update job status
      (map-set manufacturing-jobs
        { job-id: job-id }
        (merge job-data {
          status: "in-progress",
          started-at: (some stacks-block-height)
        })
      )
      
      ;; Update printer status
      (let
        (
          (printer-data (unwrap-panic (map-get? printers { printer-id: (get printer-id job-data) })))
        )
        (map-set printers
          { printer-id: (get printer-id job-data) }
          (merge printer-data { current-job: (some job-id) })
        )
      )
      (ok true)
    )
    err-job-not-found
  )
)

;; Complete a manufacturing job
(define-public (complete-job (job-id uint) (quality-rating uint))
  (match (map-get? manufacturing-jobs { job-id: job-id })
    job-data
    (begin
      (asserts! (is-authorized-operator (get printer-id job-data) tx-sender) err-unauthorized)
      (asserts! (is-eq (get status job-data) "in-progress") err-unauthorized)
      (asserts! (and (<= quality-rating u100) (>= quality-rating u1)) err-unauthorized)
      
      ;; Update job status
      (map-set manufacturing-jobs
        { job-id: job-id }
        (merge job-data {
          status: "completed",
          completed-at: (some stacks-block-height),
          quality-rating: (some quality-rating)
        })
      )
      
      ;; Update printer status and reputation
      (let
        (
          (printer-data (unwrap-panic (map-get? printers { printer-id: (get printer-id job-data) })))
          (printer-owner (get owner printer-data))
          (payment (get payment-amount job-data))
          (owner-balance (default-to u0 (get balance (map-get? user-balances { user: printer-owner }))))
        )
        (map-set printers
          { printer-id: (get printer-id job-data) }
          (merge printer-data { current-job: none })
        )
        
        ;; Pay the printer owner
        (map-set user-balances
          { user: printer-owner }
          { balance: (+ owner-balance payment) }
        )
        
        ;; Update reputation
        (update-printer-reputation (get printer-id job-data) quality-rating)
      )
      
      (var-set active-jobs (- (var-get active-jobs) u1))
      (ok true)
    )
    err-job-not-found
  )
)

;; Deposit funds to user balance
(define-public (deposit-funds (amount uint))
  (let
    (
      (current-balance (default-to u0 (get balance (map-get? user-balances { user: tx-sender }))))
    )
    (map-set user-balances
      { user: tx-sender }
      { balance: (+ current-balance amount) }
    )
    (ok (+ current-balance amount))
  )
)

;; Add authorized operator to a printer
(define-public (add-operator (printer-id uint) (operator principal))
  (begin
    (asserts! (is-printer-owner printer-id tx-sender) err-unauthorized)
    (map-set printer-operators
      { printer-id: printer-id, operator: operator }
      { authorized: true }
    )
    (ok true)
  )
)

;; Read-only Functions

;; Get printer information
(define-read-only (get-printer (printer-id uint))
  (map-get? printers { printer-id: printer-id })
)

;; Get job information
(define-read-only (get-job (job-id uint))
  (map-get? manufacturing-jobs { job-id: job-id })
)

;; Get user balance
(define-read-only (get-balance (user principal))
  (default-to u0 (get balance (map-get? user-balances { user: user })))
)

;; Get total printers
(define-read-only (get-total-printers)
  (var-get total-printers)
)

;; Get active jobs count
(define-read-only (get-active-jobs)
  (var-get active-jobs)
)

;; Check if user is authorized operator
(define-read-only (is-operator-authorized (printer-id uint) (operator principal))
  (is-authorized-operator printer-id operator)
)

