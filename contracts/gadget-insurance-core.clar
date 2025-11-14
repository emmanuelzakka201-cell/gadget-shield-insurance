;; Gadget Shield Insurance - Decentralized Device Coverage Platform
;; A community-pooled insurance system with on-chain claim validation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-insufficient-funds (err u101))
(define-constant err-invalid-plan (err u102))
(define-constant err-policy-not-found (err u103))
(define-constant err-claim-not-found (err u104))
(define-constant err-already-voted (err u105))
(define-constant err-claim-already-processed (err u106))
(define-constant err-invalid-amount (err u107))
(define-constant err-device-already-registered (err u108))
(define-constant err-policy-expired (err u109))
(define-constant err-claim-not-approved (err u110))
(define-constant err-voting-closed (err u111))
(define-constant err-invalid-coverage (err u112))
(define-constant err-pool-insufficient (err u113))

;; Claim status codes
(define-constant status-pending u1)
(define-constant status-approved u2)
(define-constant status-rejected u3)
(define-constant status-paid u4)

;; Data Variables
(define-data-var total-pool-balance uint u0)
(define-data-var policy-id-nonce uint u0)
(define-data-var claim-id-nonce uint u0)
(define-data-var plan-id-nonce uint u0)
(define-data-var minimum-votes-required uint u3)
(define-data-var vote-approval-threshold uint u66) ;; 66% required

;; Data Maps

;; Coverage Plans: Define insurance tiers
(define-map coverage-plans
  { plan-id: uint }
  {
    plan-name: (string-ascii 50),
    monthly-premium: uint,
    coverage-amount: uint,
    coverage-duration: uint,
    device-category: (string-ascii 30),
    is-active: bool
  }
)

;; Pool Contributions: Track member deposits
(define-map pool-contributions
  { contributor: principal }
  {
    total-contributed: uint,
    contribution-count: uint,
    last-contribution-block: uint
  }
)

;; Policies: Active device coverage
(define-map policies
  { policy-id: uint }
  {
    owner: principal,
    device-id: (string-ascii 100),
    device-type: (string-ascii 50),
    device-value: uint,
    plan-id: uint,
    purchase-block: uint,
    expiry-block: uint,
    total-premium-paid: uint,
    is-active: bool
  }
)

;; Device Registry: Prevent duplicate registrations
(define-map device-registry
  { device-id: (string-ascii 100) }
  { policy-id: uint, registered: bool }
)

;; Claims: Damage claims submitted
(define-map claims
  { claim-id: uint }
  {
    policy-id: uint,
    claimant: principal,
    claim-amount: uint,
    damage-description: (string-ascii 200),
    evidence-hash: (string-ascii 64),
    submission-block: uint,
    status: uint,
    votes-for: uint,
    votes-against: uint,
    total-voters: uint
  }
)

;; Claim Votes: Track individual votes
(define-map claim-votes
  { claim-id: uint, voter: principal }
  {
    vote-weight: uint,
    vote-for: bool,
    voted-block: uint
  }
)

;; Read-only functions

(define-read-only (get-pool-balance)
  (ok (var-get total-pool-balance))
)

(define-read-only (get-contribution (contributor principal))
  (ok (map-get? pool-contributions { contributor: contributor }))
)

(define-read-only (get-coverage-plan (plan-id uint))
  (ok (map-get? coverage-plans { plan-id: plan-id }))
)

(define-read-only (get-policy (policy-id uint))
  (ok (map-get? policies { policy-id: policy-id }))
)

(define-read-only (get-claim (claim-id uint))
  (ok (map-get? claims { claim-id: claim-id }))
)

(define-read-only (get-claim-vote (claim-id uint) (voter principal))
  (ok (map-get? claim-votes { claim-id: claim-id, voter: voter }))
)

(define-read-only (get-device-registration (device-id (string-ascii 100)))
  (ok (map-get? device-registry { device-id: device-id }))
)

(define-read-only (get-next-policy-id)
  (ok (var-get policy-id-nonce))
)

(define-read-only (get-next-claim-id)
  (ok (var-get claim-id-nonce))
)

(define-read-only (calculate-claim-approval-percentage (claim-id uint))
  (let
    (
      (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) err-claim-not-found))
      (votes-for (get votes-for claim-data))
      (votes-against (get votes-against claim-data))
      (total-votes (+ votes-for votes-against))
    )
    (if (is-eq total-votes u0)
      (ok u0)
      (ok (/ (* votes-for u100) total-votes))
    )
  )
)

;; Public functions

;; Initialize a new coverage plan (owner only)
(define-public (create-coverage-plan
    (plan-name (string-ascii 50))
    (monthly-premium uint)
    (coverage-amount uint)
    (coverage-duration uint)
    (device-category (string-ascii 30))
  )
  (let
    (
      (new-plan-id (+ (var-get plan-id-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> monthly-premium u0) err-invalid-amount)
    (asserts! (> coverage-amount u0) err-invalid-amount)
    (asserts! (> coverage-duration u0) err-invalid-amount)
    
    (map-set coverage-plans
      { plan-id: new-plan-id }
      {
        plan-name: plan-name,
        monthly-premium: monthly-premium,
        coverage-amount: coverage-amount,
        coverage-duration: coverage-duration,
        device-category: device-category,
        is-active: true
      }
    )
    (var-set plan-id-nonce new-plan-id)
    (ok new-plan-id)
  )
)

;; Contribute to the premium pool
(define-public (contribute-to-pool (amount uint))
  (let
    (
      (contributor tx-sender)
      (current-contribution (default-to
        { total-contributed: u0, contribution-count: u0, last-contribution-block: u0 }
        (map-get? pool-contributions { contributor: contributor })
      ))
    )
    (asserts! (> amount u0) err-invalid-amount)
    
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (map-set pool-contributions
      { contributor: contributor }
      {
        total-contributed: (+ (get total-contributed current-contribution) amount),
        contribution-count: (+ (get contribution-count current-contribution) u1),
        last-contribution-block: stacks-block-height
      }
    )
    
    (var-set total-pool-balance (+ (var-get total-pool-balance) amount))
    (ok true)
  )
)

;; Register a device and purchase coverage
(define-public (register-device-coverage
    (device-id (string-ascii 100))
    (device-type (string-ascii 50))
    (device-value uint)
    (plan-id uint)
  )
  (let
    (
      (new-policy-id (+ (var-get policy-id-nonce) u1))
      (plan-data (unwrap! (map-get? coverage-plans { plan-id: plan-id }) err-invalid-plan))
      (premium (get monthly-premium plan-data))
      (duration (get coverage-duration plan-data))
      (device-exists (map-get? device-registry { device-id: device-id }))
    )
    (asserts! (is-none device-exists) err-device-already-registered)
    (asserts! (get is-active plan-data) err-invalid-plan)
    (asserts! (> device-value u0) err-invalid-amount)
    (asserts! (<= device-value (get coverage-amount plan-data)) err-invalid-coverage)
    
    (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
    
    (map-set policies
      { policy-id: new-policy-id }
      {
        owner: tx-sender,
        device-id: device-id,
        device-type: device-type,
        device-value: device-value,
        plan-id: plan-id,
        purchase-block: stacks-block-height,
        expiry-block: (+ stacks-block-height duration),
        total-premium-paid: premium,
        is-active: true
      }
    )
    
    (map-set device-registry
      { device-id: device-id }
      { policy-id: new-policy-id, registered: true }
    )
    
    (var-set total-pool-balance (+ (var-get total-pool-balance) premium))
    (var-set policy-id-nonce new-policy-id)
    (ok new-policy-id)
  )
)

;; Submit an insurance claim
(define-public (submit-claim
    (policy-id uint)
    (claim-amount uint)
    (damage-description (string-ascii 200))
    (evidence-hash (string-ascii 64))
  )
  (let
    (
      (new-claim-id (+ (var-get claim-id-nonce) u1))
      (policy-data (unwrap! (map-get? policies { policy-id: policy-id }) err-policy-not-found))
      (plan-data (unwrap! (map-get? coverage-plans { plan-id: (get plan-id policy-data) }) err-invalid-plan))
    )
    (asserts! (is-eq tx-sender (get owner policy-data)) err-owner-only)
    (asserts! (get is-active policy-data) err-policy-expired)
    (asserts! (< stacks-block-height (get expiry-block policy-data)) err-policy-expired)
    (asserts! (> claim-amount u0) err-invalid-amount)
    (asserts! (<= claim-amount (get coverage-amount plan-data)) err-invalid-coverage)
    
    (map-set claims
      { claim-id: new-claim-id }
      {
        policy-id: policy-id,
        claimant: tx-sender,
        claim-amount: claim-amount,
        damage-description: damage-description,
        evidence-hash: evidence-hash,
        submission-block: stacks-block-height,
        status: status-pending,
        votes-for: u0,
        votes-against: u0,
        total-voters: u0
      }
    )
    
    (var-set claim-id-nonce new-claim-id)
    (ok new-claim-id)
  )
)

;; Vote on a pending claim
(define-public (vote-on-claim (claim-id uint) (vote-for bool))
  (let
    (
      (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) err-claim-not-found))
      (voter-contribution (unwrap! (map-get? pool-contributions { contributor: tx-sender }) err-insufficient-funds))
      (vote-weight (get total-contributed voter-contribution))
      (existing-vote (map-get? claim-votes { claim-id: claim-id, voter: tx-sender }))
    )
    (asserts! (is-none existing-vote) err-already-voted)
    (asserts! (is-eq (get status claim-data) status-pending) err-claim-already-processed)
    (asserts! (> vote-weight u0) err-insufficient-funds)
    
    (map-set claim-votes
      { claim-id: claim-id, voter: tx-sender }
      {
        vote-weight: vote-weight,
        vote-for: vote-for,
        voted-block: stacks-block-height
      }
    )
    
    (map-set claims
      { claim-id: claim-id }
      (merge claim-data
        {
          votes-for: (if vote-for (+ (get votes-for claim-data) vote-weight) (get votes-for claim-data)),
          votes-against: (if vote-for (get votes-against claim-data) (+ (get votes-against claim-data) vote-weight)),
          total-voters: (+ (get total-voters claim-data) u1)
        }
      )
    )
    (ok true)
  )
)

;; Finalize claim and execute payout if approved
(define-public (finalize-claim (claim-id uint))
  (let
    (
      (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) err-claim-not-found))
      (approval-percentage (unwrap! (calculate-claim-approval-percentage claim-id) err-claim-not-found))
      (claim-amount (get claim-amount claim-data))
      (claimant (get claimant claim-data))
    )
    (asserts! (is-eq (get status claim-data) status-pending) err-claim-already-processed)
    (asserts! (>= (get total-voters claim-data) (var-get minimum-votes-required)) err-voting-closed)
    
    (if (>= approval-percentage (var-get vote-approval-threshold))
      (begin
        (asserts! (>= (var-get total-pool-balance) claim-amount) err-pool-insufficient)
        (try! (as-contract (stx-transfer? claim-amount tx-sender claimant)))
        (var-set total-pool-balance (- (var-get total-pool-balance) claim-amount))
        (map-set claims
          { claim-id: claim-id }
          (merge claim-data { status: status-paid })
        )
        (ok status-paid)
      )
      (begin
        (map-set claims
          { claim-id: claim-id }
          (merge claim-data { status: status-rejected })
        )
        (ok status-rejected)
      )
    )
  )
)

;; Deactivate a coverage plan (owner only)
(define-public (deactivate-plan (plan-id uint))
  (let
    (
      (plan-data (unwrap! (map-get? coverage-plans { plan-id: plan-id }) err-invalid-plan))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set coverage-plans
      { plan-id: plan-id }
      (merge plan-data { is-active: false })
    )
    (ok true)
  )
)

;; Update voting requirements (owner only)
(define-public (update-voting-parameters (min-votes uint) (approval-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> min-votes u0) err-invalid-amount)
    (asserts! (<= approval-threshold u100) err-invalid-amount)
    (asserts! (>= approval-threshold u50) err-invalid-amount)
    (var-set minimum-votes-required min-votes)
    (var-set vote-approval-threshold approval-threshold)
    (ok true)
  )
)

;; Renew policy coverage
(define-public (renew-policy (policy-id uint))
  (let
    (
      (policy-data (unwrap! (map-get? policies { policy-id: policy-id }) err-policy-not-found))
      (plan-data (unwrap! (map-get? coverage-plans { plan-id: (get plan-id policy-data) }) err-invalid-plan))
      (premium (get monthly-premium plan-data))
      (duration (get coverage-duration plan-data))
    )
    (asserts! (is-eq tx-sender (get owner policy-data)) err-owner-only)
    (asserts! (get is-active plan-data) err-invalid-plan)
    
    (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
    
    (map-set policies
      { policy-id: policy-id }
      (merge policy-data
        {
          expiry-block: (+ stacks-block-height duration),
          total-premium-paid: (+ (get total-premium-paid policy-data) premium),
          is-active: true
        }
      )
    )
    
    (var-set total-pool-balance (+ (var-get total-pool-balance) premium))
    (ok true)
  )
)

;; Cancel policy (owner only)
(define-public (cancel-policy (policy-id uint))
  (let
    (
      (policy-data (unwrap! (map-get? policies { policy-id: policy-id }) err-policy-not-found))
    )
    (asserts! (is-eq tx-sender (get owner policy-data)) err-owner-only)
    (map-set policies
      { policy-id: policy-id }
      (merge policy-data { is-active: false })
    )
    (ok true)
  )
)

;; title: gadget-insurance-core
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

