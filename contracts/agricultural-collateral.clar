;; Agricultural Loan Collateralization Platform
;; Enables farmers to tokenize land and harvest assets as collateral for loans

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-insufficient-collateral (err u105))
(define-constant err-loan-not-active (err u106))
(define-constant err-loan-already-funded (err u107))
(define-constant err-asset-already-collateralized (err u108))
(define-constant err-payment-exceeds-balance (err u109))
(define-constant err-loan-not-defaulted (err u110))
(define-constant err-contract-paused (err u111))
(define-constant err-invalid-parameters (err u112))
(define-constant err-asset-locked (err u113))

;; Asset type constants
(define-constant asset-type-land u1)
(define-constant asset-type-harvest u2)

;; Loan status constants
(define-constant loan-status-requested u1)
(define-constant loan-status-active u2)
(define-constant loan-status-repaid u3)
(define-constant loan-status-defaulted u4)

;; Data Variables
(define-data-var asset-id-nonce uint u0)
(define-data-var loan-id-nonce uint u0)
(define-data-var platform-fee-percentage uint u200) ;; 2% in basis points
(define-data-var contract-paused bool false)

;; Data Maps

;; Agricultural Asset Registry
(define-map agricultural-assets
  { asset-id: uint }
  {
    owner: principal,
    asset-type: uint,
    description: (string-ascii 256),
    location: (string-ascii 128),
    size-in-acres: uint,
    estimated-value: uint,
    is-collateralized: bool,
    registered-at: uint,
    metadata: (string-ascii 256)
  }
)

;; Loan Registry
(define-map loans
  { loan-id: uint }
  {
    borrower: principal,
    lender: (optional principal),
    collateral-asset-id: uint,
    loan-amount: uint,
    interest-rate: uint, ;; basis points per year
    duration-blocks: uint,
    amount-repaid: uint,
    status: uint,
    requested-at: uint,
    funded-at: (optional uint),
    due-at: (optional uint)
  }
)

;; Collateral Tracking
(define-map asset-to-loan
  { asset-id: uint }
  { loan-id: uint }
)

;; User Asset Ownership Tracking
(define-map user-assets
  { owner: principal, asset-id: uint }
  { exists: bool }
)

;; User Loan Tracking
(define-map user-loans
  { user: principal, loan-id: uint }
  { is-borrower: bool, is-lender: bool }
)

;; Platform Statistics
(define-map platform-stats
  { key: (string-ascii 32) }
  { value: uint }
)

;; Read-only functions

(define-read-only (get-asset-details (asset-id uint))
  (map-get? agricultural-assets { asset-id: asset-id })
)

(define-read-only (get-loan-details (loan-id uint))
  (map-get? loans { loan-id: loan-id })
)

(define-read-only (get-collateral-loan (asset-id uint))
  (map-get? asset-to-loan { asset-id: asset-id })
)

(define-read-only (is-asset-owner (asset-id uint) (user principal))
  (match (map-get? agricultural-assets { asset-id: asset-id })
    asset (is-eq (get owner asset) user)
    false
  )
)

(define-read-only (get-platform-fee)
  (var-get platform-fee-percentage)
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (get-asset-id-nonce)
  (var-get asset-id-nonce)
)

(define-read-only (get-loan-id-nonce)
  (var-get loan-id-nonce)
)

(define-read-only (calculate-total-repayment (loan-amount uint) (interest-rate uint) (duration-blocks uint))
  (let
    (
      (interest-amount (/ (* loan-amount interest-rate) u10000))
    )
    (+ loan-amount interest-amount)
  )
)

(define-read-only (is-loan-defaulted (loan-id uint) (current-block uint))
  (match (map-get? loans { loan-id: loan-id })
    loan
    (match (get due-at loan)
      due-block
      (and 
        (is-eq (get status loan) loan-status-active)
        (>= current-block due-block)
      )
      false
    )
    false
  )
)

(define-read-only (get-loan-balance (loan-id uint))
  (match (map-get? loans { loan-id: loan-id })
    loan
    (let
      (
        (total-owed (calculate-total-repayment 
          (get loan-amount loan)
          (get interest-rate loan)
          (get duration-blocks loan)
        ))
      )
      (ok (- total-owed (get amount-repaid loan)))
    )
    err-not-found
  )
)

;; Private functions

(define-private (increment-asset-nonce)
  (let
    (
      (current-nonce (var-get asset-id-nonce))
    )
    (var-set asset-id-nonce (+ current-nonce u1))
    current-nonce
  )
)

(define-private (increment-loan-nonce)
  (let
    (
      (current-nonce (var-get loan-id-nonce))
    )
    (var-set loan-id-nonce (+ current-nonce u1))
    current-nonce
  )
)

(define-private (update-platform-stat (key (string-ascii 32)) (increment uint))
  (let
    (
      (current-value (default-to u0 (get value (map-get? platform-stats { key: key }))))
    )
    (map-set platform-stats
      { key: key }
      { value: (+ current-value increment) }
    )
  )
)

;; Public functions

;; Register land asset as potential collateral
(define-public (register-land-asset 
  (description (string-ascii 256))
  (location (string-ascii 128))
  (size-in-acres uint)
  (estimated-value uint)
  (metadata (string-ascii 256))
)
  (let
    (
      (new-asset-id (increment-asset-nonce))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (> size-in-acres u0) err-invalid-parameters)
    (asserts! (> estimated-value u0) err-invalid-parameters)
    
    (map-set agricultural-assets
      { asset-id: new-asset-id }
      {
        owner: tx-sender,
        asset-type: asset-type-land,
        description: description,
        location: location,
        size-in-acres: size-in-acres,
        estimated-value: estimated-value,
        is-collateralized: false,
        registered-at: stacks-block-height,
        metadata: metadata
      }
    )
    
    (map-set user-assets
      { owner: tx-sender, asset-id: new-asset-id }
      { exists: true }
    )
    
    (update-platform-stat "total-assets" u1)
    (ok new-asset-id)
  )
)

;; Register harvest/crop asset as potential collateral
(define-public (register-harvest-asset
  (description (string-ascii 256))
  (location (string-ascii 128))
  (size-in-acres uint)
  (estimated-value uint)
  (metadata (string-ascii 256))
)
  (let
    (
      (new-asset-id (increment-asset-nonce))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (> size-in-acres u0) err-invalid-parameters)
    (asserts! (> estimated-value u0) err-invalid-parameters)
    
    (map-set agricultural-assets
      { asset-id: new-asset-id }
      {
        owner: tx-sender,
        asset-type: asset-type-harvest,
        description: description,
        location: location,
        size-in-acres: size-in-acres,
        estimated-value: estimated-value,
        is-collateralized: false,
        registered-at: stacks-block-height,
        metadata: metadata
      }
    )
    
    (map-set user-assets
      { owner: tx-sender, asset-id: new-asset-id }
      { exists: true }
    )
    
    (update-platform-stat "total-assets" u1)
    (ok new-asset-id)
  )
)

;; Request loan with asset as collateral
(define-public (request-loan
  (collateral-asset-id uint)
  (loan-amount uint)
  (interest-rate uint)
  (duration-blocks uint)
)
  (let
    (
      (asset (unwrap! (map-get? agricultural-assets { asset-id: collateral-asset-id }) err-not-found))
      (new-loan-id (increment-loan-nonce))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (is-eq (get owner asset) tx-sender) err-unauthorized)
    (asserts! (not (get is-collateralized asset)) err-asset-already-collateralized)
    (asserts! (> loan-amount u0) err-invalid-amount)
    (asserts! (<= loan-amount (get estimated-value asset)) err-insufficient-collateral)
    (asserts! (> duration-blocks u0) err-invalid-parameters)
    
    ;; Mark asset as collateralized
    (map-set agricultural-assets
      { asset-id: collateral-asset-id }
      (merge asset { is-collateralized: true })
    )
    
    ;; Create loan record
    (map-set loans
      { loan-id: new-loan-id }
      {
        borrower: tx-sender,
        lender: none,
        collateral-asset-id: collateral-asset-id,
        loan-amount: loan-amount,
        interest-rate: interest-rate,
        duration-blocks: duration-blocks,
        amount-repaid: u0,
        status: loan-status-requested,
        requested-at: stacks-block-height,
        funded-at: none,
        due-at: none
      }
    )
    
    ;; Link asset to loan
    (map-set asset-to-loan
      { asset-id: collateral-asset-id }
      { loan-id: new-loan-id }
    )
    
    ;; Track user loan
    (map-set user-loans
      { user: tx-sender, loan-id: new-loan-id }
      { is-borrower: true, is-lender: false }
    )
    
    (update-platform-stat "total-loans" u1)
    (ok new-loan-id)
  )
)

;; Lender approves and funds the loan
(define-public (approve-and-fund-loan (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (is-eq (get status loan) loan-status-requested) err-loan-already-funded)
    (asserts! (not (is-eq tx-sender (get borrower loan))) err-unauthorized)
    
    ;; Transfer loan amount to borrower
    (try! (stx-transfer? (get loan-amount loan) tx-sender (get borrower loan)))
    
    ;; Update loan status
    (map-set loans
      { loan-id: loan-id }
      (merge loan {
        lender: (some tx-sender),
        status: loan-status-active,
        funded-at: (some stacks-block-height),
        due-at: (some (+ stacks-block-height (get duration-blocks loan)))
      })
    )
    
    ;; Track lender
    (map-set user-loans
      { user: tx-sender, loan-id: loan-id }
      { is-borrower: false, is-lender: true }
    )
    
    (update-platform-stat "total-funded" u1)
    (ok true)
  )
)

;; Borrower makes repayment
(define-public (make-repayment (loan-id uint) (payment-amount uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
      (lender (unwrap! (get lender loan) err-not-found))
      (total-owed (calculate-total-repayment 
        (get loan-amount loan)
        (get interest-rate loan)
        (get duration-blocks loan)
      ))
      (remaining-balance (- total-owed (get amount-repaid loan)))
      (new-amount-repaid (+ (get amount-repaid loan) payment-amount))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (is-eq tx-sender (get borrower loan)) err-unauthorized)
    (asserts! (is-eq (get status loan) loan-status-active) err-loan-not-active)
    (asserts! (<= payment-amount remaining-balance) err-payment-exceeds-balance)
    (asserts! (> payment-amount u0) err-invalid-amount)
    
    ;; Transfer payment to lender
    (try! (stx-transfer? payment-amount tx-sender lender))
    
    ;; Check if loan is fully repaid
    (if (is-eq new-amount-repaid total-owed)
      (begin
        ;; Mark loan as repaid
        (map-set loans
          { loan-id: loan-id }
          (merge loan {
            amount-repaid: new-amount-repaid,
            status: loan-status-repaid
          })
        )
        
        ;; Release collateral
        (let
          (
            (asset (unwrap! (map-get? agricultural-assets { asset-id: (get collateral-asset-id loan) }) err-not-found))
          )
          (map-set agricultural-assets
            { asset-id: (get collateral-asset-id loan) }
            (merge asset { is-collateralized: false })
          )
        )
        (update-platform-stat "total-repaid" u1)
      )
      ;; Partial payment
      (map-set loans
        { loan-id: loan-id }
        (merge loan { amount-repaid: new-amount-repaid })
      )
    )
    
    (ok new-amount-repaid)
  )
)

;; Lender claims collateral after default
(define-public (claim-defaulted-collateral (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
      (lender (unwrap! (get lender loan) err-not-found))
      (asset (unwrap! (map-get? agricultural-assets { asset-id: (get collateral-asset-id loan) }) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (is-eq tx-sender lender) err-unauthorized)
    (asserts! (is-loan-defaulted loan-id stacks-block-height) err-loan-not-defaulted)
    
    ;; Transfer asset ownership to lender
    (map-set agricultural-assets
      { asset-id: (get collateral-asset-id loan) }
      (merge asset { 
        owner: lender,
        is-collateralized: false
      })
    )
    
    ;; Update loan status
    (map-set loans
      { loan-id: loan-id }
      (merge loan { status: loan-status-defaulted })
    )
    
    ;; Update asset ownership tracking
    (map-delete user-assets { owner: (get borrower loan), asset-id: (get collateral-asset-id loan) })
    (map-set user-assets
      { owner: lender, asset-id: (get collateral-asset-id loan) }
      { exists: true }
    )
    
    (update-platform-stat "total-defaults" u1)
    (ok true)
  )
)

;; Update asset valuation (owner only)
(define-public (update-asset-valuation (asset-id uint) (new-value uint))
  (let
    (
      (asset (unwrap! (map-get? agricultural-assets { asset-id: asset-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner asset)) err-unauthorized)
    (asserts! (not (get is-collateralized asset)) err-asset-locked)
    (asserts! (> new-value u0) err-invalid-amount)
    
    (map-set agricultural-assets
      { asset-id: asset-id }
      (merge asset { estimated-value: new-value })
    )
    
    (ok true)
  )
)

;; Platform governance functions

(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused (not (var-get contract-paused)))
    (ok (var-get contract-paused))
  )
)

(define-public (update-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u1000) err-invalid-parameters) ;; Max 10%
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)

