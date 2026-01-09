;; Tech Hardware Lending Library Smart Contract
;; Enables peer-to-peer lending of technology hardware with tokenized access

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-not-available (err u104))
(define-constant err-insufficient-payment (err u105))
(define-constant err-invalid-rental (err u106))
(define-constant err-equipment-in-use (err u107))
(define-constant err-invalid-parameters (err u108))
(define-constant err-already-returned (err u109))
(define-constant err-rental-not-expired (err u110))
(define-constant err-invalid-status (err u111))

;; Equipment status constants
(define-constant status-available u1)
(define-constant status-rented u2)
(define-constant status-maintenance u3)
(define-constant status-retired u4)

;; Grace period for returns (in blocks, ~1 day)
(define-constant grace-period-blocks u144)

;; Platform fee percentage (2%)
(define-constant platform-fee-percent u2)

;; Data Variables
(define-data-var equipment-counter uint u0)
(define-data-var rental-counter uint u0)
(define-data-var total-platform-fees uint u0)

;; Equipment Data Map
(define-map equipment
  { equipment-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 50),
    daily-rate: uint,
    security-deposit: uint,
    status: uint,
    total-rentals: uint,
    rating-sum: uint,
    rating-count: uint,
    created-at: uint,
    updated-at: uint
  }
)

;; Active Rental Data Map
(define-map rentals
  { rental-id: uint }
  {
    equipment-id: uint,
    borrower: principal,
    lender: principal,
    start-block: uint,
    end-block: uint,
    daily-rate: uint,
    total-cost: uint,
    security-deposit: uint,
    returned: bool,
    return-block: uint,
    damage-claimed: bool,
    damage-amount: uint
  }
)

;; User Reputation Map
(define-map user-reputation
  { user: principal }
  {
    total-as-lender: uint,
    total-as-borrower: uint,
    successful-lends: uint,
    successful-borrows: uint,
    late-returns: uint,
    damage-reports: uint,
    reputation-score: uint
  }
)

;; Equipment to Active Rental Mapping
(define-map equipment-current-rental
  { equipment-id: uint }
  { rental-id: uint }
)

;; Access Token Map (for verification)
(define-map access-tokens
  { rental-id: uint, borrower: principal }
  { active: bool, granted-at: uint }
)

;; Read-only functions

(define-read-only (get-equipment (equipment-id uint))
  (map-get? equipment { equipment-id: equipment-id })
)

(define-read-only (get-rental (rental-id uint))
  (map-get? rentals { rental-id: rental-id })
)

(define-read-only (get-user-reputation (user principal))
  (default-to
    { total-as-lender: u0, total-as-borrower: u0, successful-lends: u0,
      successful-borrows: u0, late-returns: u0, damage-reports: u0, reputation-score: u100 }
    (map-get? user-reputation { user: user })
  )
)

(define-read-only (get-equipment-counter)
  (var-get equipment-counter)
)

(define-read-only (get-rental-counter)
  (var-get rental-counter)
)

(define-read-only (get-active-rental (equipment-id uint))
  (map-get? equipment-current-rental { equipment-id: equipment-id })
)

(define-read-only (has-valid-access-token (rental-id uint) (borrower principal))
  (match (map-get? access-tokens { rental-id: rental-id, borrower: borrower })
    token (get active token)
    false
  )
)

(define-read-only (calculate-platform-fee (amount uint))
  (/ (* amount platform-fee-percent) u100)
)

(define-read-only (get-total-platform-fees)
  (var-get total-platform-fees)
)

(define-read-only (is-equipment-available (equipment-id uint))
  (match (get-equipment equipment-id)
    equipment-data (is-eq (get status equipment-data) status-available)
    false
  )
)

(define-read-only (calculate-rental-cost (daily-rate uint) (duration-blocks uint))
  (let
    (
      (days (/ duration-blocks u144))
      (base-cost (* daily-rate days))
    )
    base-cost
  )
)

;; Private functions

(define-private (update-lender-reputation (lender principal) (successful bool))
  (let
    (
      (current-rep (get-user-reputation lender))
      (new-total (+ (get total-as-lender current-rep) u1))
      (new-successful (if successful (+ (get successful-lends current-rep) u1) (get successful-lends current-rep)))
      (new-score (if (> new-total u0) (/ (* new-successful u100) new-total) u100))
    )
    (map-set user-reputation
      { user: lender }
      (merge current-rep {
        total-as-lender: new-total,
        successful-lends: new-successful,
        reputation-score: new-score
      })
    )
  )
)

(define-private (update-borrower-reputation (borrower principal) (successful bool) (late bool))
  (let
    (
      (current-rep (get-user-reputation borrower))
      (new-total (+ (get total-as-borrower current-rep) u1))
      (new-successful (if successful (+ (get successful-borrows current-rep) u1) (get successful-borrows current-rep)))
      (new-late (if late (+ (get late-returns current-rep) u1) (get late-returns current-rep)))
      (new-score (if (> new-total u0) 
        (/ (* (- new-successful new-late) u100) new-total)
        u100))
    )
    (map-set user-reputation
      { user: borrower }
      (merge current-rep {
        total-as-borrower: new-total,
        successful-borrows: new-successful,
        late-returns: new-late,
        reputation-score: new-score
      })
    )
  )
)

;; Public functions

(define-public (register-equipment 
    (name (string-ascii 100))
    (description (string-ascii 500))
    (category (string-ascii 50))
    (daily-rate uint)
    (security-deposit uint)
  )
  (let
    (
      (equipment-id (+ (var-get equipment-counter) u1))
    )
    (asserts! (> daily-rate u0) err-invalid-parameters)
    (asserts! (> security-deposit u0) err-invalid-parameters)
    
    (map-set equipment
      { equipment-id: equipment-id }
      {
        owner: tx-sender,
        name: name,
        description: description,
        category: category,
        daily-rate: daily-rate,
        security-deposit: security-deposit,
        status: status-available,
        total-rentals: u0,
        rating-sum: u0,
        rating-count: u0,
        created-at: burn-block-height,
        updated-at: burn-block-height
      }
    )
    
    (var-set equipment-counter equipment-id)
    (ok equipment-id)
  )
)

(define-public (update-equipment-status (equipment-id uint) (new-status uint))
  (let
    (
      (equipment-data (unwrap! (get-equipment equipment-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner equipment-data)) err-unauthorized)
    (asserts! (is-none (get-active-rental equipment-id)) err-equipment-in-use)
    
    (map-set equipment
      { equipment-id: equipment-id }
      (merge equipment-data { status: new-status, updated-at: burn-block-height })
    )
    (ok true)
  )
)

(define-public (rent-equipment (equipment-id uint) (duration-blocks uint))
  (let
    (
      (equipment-data (unwrap! (get-equipment equipment-id) err-not-found))
      (rental-id (+ (var-get rental-counter) u1))
      (rental-cost (calculate-rental-cost (get daily-rate equipment-data) duration-blocks))
      (total-payment (+ rental-cost (get security-deposit equipment-data)))
      (platform-fee (calculate-platform-fee rental-cost))
      (lender-amount (- rental-cost platform-fee))
    )
    (asserts! (is-eq (get status equipment-data) status-available) err-not-available)
    (asserts! (is-none (get-active-rental equipment-id)) err-equipment-in-use)
    (asserts! (> duration-blocks u0) err-invalid-parameters)
    (asserts! (not (is-eq tx-sender (get owner equipment-data))) err-unauthorized)
    
    ;; Transfer total payment from borrower
    (try! (stx-transfer? total-payment tx-sender (as-contract tx-sender)))
    
    ;; Transfer rental fee to lender
    (try! (as-contract (stx-transfer? lender-amount tx-sender (get owner equipment-data))))
    
    ;; Update platform fees
    (var-set total-platform-fees (+ (var-get total-platform-fees) platform-fee))
    
    ;; Create rental record
    (map-set rentals
      { rental-id: rental-id }
      {
        equipment-id: equipment-id,
        borrower: tx-sender,
        lender: (get owner equipment-data),
        start-block: burn-block-height,
        end-block: (+ burn-block-height duration-blocks),
        daily-rate: (get daily-rate equipment-data),
        total-cost: rental-cost,
        security-deposit: (get security-deposit equipment-data),
        returned: false,
        return-block: u0,
        damage-claimed: false,
        damage-amount: u0
      }
    )
    
    ;; Link equipment to rental
    (map-set equipment-current-rental
      { equipment-id: equipment-id }
      { rental-id: rental-id }
    )
    
    ;; Grant access token
    (map-set access-tokens
      { rental-id: rental-id, borrower: tx-sender }
      { active: true, granted-at: burn-block-height }
    )
    
    ;; Update equipment status
    (map-set equipment
      { equipment-id: equipment-id }
      (merge equipment-data {
        status: status-rented,
        total-rentals: (+ (get total-rentals equipment-data) u1),
        updated-at: burn-block-height
      })
    )
    
    (var-set rental-counter rental-id)
    (ok rental-id)
  )
)

(define-public (return-equipment (rental-id uint))
  (let
    (
      (rental-data (unwrap! (get-rental rental-id) err-not-found))
      (equipment-data (unwrap! (get-equipment (get equipment-id rental-data)) err-not-found))
      (is-late (> burn-block-height (+ (get end-block rental-data) grace-period-blocks)))
    )
    (asserts! (is-eq tx-sender (get borrower rental-data)) err-unauthorized)
    (asserts! (not (get returned rental-data)) err-already-returned)
    
    ;; Return security deposit to borrower
    (try! (as-contract (stx-transfer? (get security-deposit rental-data) tx-sender (get borrower rental-data))))
    
    ;; Update rental record
    (map-set rentals
      { rental-id: rental-id }
      (merge rental-data {
        returned: true,
        return-block: burn-block-height
      })
    )
    
    ;; Revoke access token
    (map-set access-tokens
      { rental-id: rental-id, borrower: tx-sender }
      { active: false, granted-at: burn-block-height }
    )
    
    ;; Remove equipment rental link
    (map-delete equipment-current-rental { equipment-id: (get equipment-id rental-data) })
    
    ;; Update equipment status
    (map-set equipment
      { equipment-id: (get equipment-id rental-data) }
      (merge equipment-data {
        status: status-available,
        updated-at: burn-block-height
      })
    )
    
    ;; Update reputations
    (update-lender-reputation (get lender rental-data) true)
    (update-borrower-reputation (get borrower rental-data) true is-late)
    
    (ok true)
  )
)

(define-public (claim-damage (rental-id uint) (damage-amount uint))
  (let
    (
      (rental-data (unwrap! (get-rental rental-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get lender rental-data)) err-unauthorized)
    (asserts! (get returned rental-data) err-invalid-rental)
    (asserts! (not (get damage-claimed rental-data)) err-already-exists)
    (asserts! (<= damage-amount (get security-deposit rental-data)) err-invalid-parameters)
    
    ;; Transfer damage amount from contract to lender
    (if (> damage-amount u0)
      (try! (as-contract (stx-transfer? damage-amount tx-sender (get lender rental-data))))
      true
    )
    
    ;; Update rental record
    (map-set rentals
      { rental-id: rental-id }
      (merge rental-data {
        damage-claimed: true,
        damage-amount: damage-amount
      })
    )
    
    ;; Update borrower reputation for damage
    (let
      (
        (current-rep (get-user-reputation (get borrower rental-data)))
      )
      (map-set user-reputation
        { user: (get borrower rental-data) }
        (merge current-rep {
          damage-reports: (+ (get damage-reports current-rep) u1)
        })
      )
    )
    
    (ok true)
  )
)

(define-public (rate-equipment (equipment-id uint) (rating uint))
  (let
    (
      (equipment-data (unwrap! (get-equipment equipment-id) err-not-found))
    )
    (asserts! (and (>= rating u1) (<= rating u5)) err-invalid-parameters)
    
    (map-set equipment
      { equipment-id: equipment-id }
      (merge equipment-data {
        rating-sum: (+ (get rating-sum equipment-data) rating),
        rating-count: (+ (get rating-count equipment-data) u1),
        updated-at: burn-block-height
      })
    )
    (ok true)
  )
)

(define-public (withdraw-platform-fees)
  (let
    (
      (fees (var-get total-platform-fees))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> fees u0) err-invalid-parameters)
    
    (try! (as-contract (stx-transfer? fees tx-sender contract-owner)))
    (var-set total-platform-fees u0)
    (ok fees)
  )
)

(define-public (extend-rental (rental-id uint) (additional-blocks uint))
  (let
    (
      (rental-data (unwrap! (get-rental rental-id) err-not-found))
      (equipment-data (unwrap! (get-equipment (get equipment-id rental-data)) err-not-found))
      (additional-cost (calculate-rental-cost (get daily-rate rental-data) additional-blocks))
      (platform-fee (calculate-platform-fee additional-cost))
      (lender-amount (- additional-cost platform-fee))
    )
    (asserts! (is-eq tx-sender (get borrower rental-data)) err-unauthorized)
    (asserts! (not (get returned rental-data)) err-already-returned)
    (asserts! (> additional-blocks u0) err-invalid-parameters)
    
    ;; Transfer additional payment from borrower
    (try! (stx-transfer? additional-cost tx-sender (as-contract tx-sender)))
    
    ;; Transfer to lender
    (try! (as-contract (stx-transfer? lender-amount tx-sender (get lender rental-data))))
    
    ;; Update platform fees
    (var-set total-platform-fees (+ (var-get total-platform-fees) platform-fee))
    
    ;; Update rental record
    (map-set rentals
      { rental-id: rental-id }
      (merge rental-data {
        end-block: (+ (get end-block rental-data) additional-blocks),
        total-cost: (+ (get total-cost rental-data) additional-cost)
      })
    )
    
    (ok true)
  )
)

;; Initialize default reputation for contract owner
(map-set user-reputation
  { user: contract-owner }
  {
    total-as-lender: u0,
    total-as-borrower: u0,
    successful-lends: u0,
    successful-borrows: u0,
    late-returns: u0,
    damage-reports: u0,
    reputation-score: u100
  }
)


