;; RenoFi - Blockchain Home Renovation Funding Platform
;; Milestone-based payment system for home renovation projects

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-project-not-active (err u106))
(define-constant err-milestone-not-pending (err u107))
(define-constant err-milestone-already-completed (err u108))
(define-constant err-invalid-status (err u109))
(define-constant err-dispute-active (err u110))
(define-constant err-all-milestones-not-complete (err u111))
(define-constant err-invalid-milestone (err u112))
(define-constant err-payment-failed (err u113))
(define-constant err-invalid-parameters (err u114))
(define-constant err-project-locked (err u115))

;; Project status constants
(define-constant status-pending u1)
(define-constant status-active u2)
(define-constant status-paused u3)
(define-constant status-completed u4)
(define-constant status-cancelled u5)
(define-constant status-disputed u6)

;; Milestone status constants
(define-constant milestone-pending u1)
(define-constant milestone-in-progress u2)
(define-constant milestone-submitted u3)
(define-constant milestone-verified u4)
(define-constant milestone-paid u5)
(define-constant milestone-rejected u6)

;; Data Variables
(define-data-var project-nonce uint u0)
(define-data-var milestone-nonce uint u0)
(define-data-var total-projects uint u0)
(define-data-var total-escrow-amount uint u0)
(define-data-var platform-fee-percentage uint u2) ;; 2% platform fee

;; Data Maps

;; Project storage
(define-map projects
  { project-id: uint }
  {
    homeowner: principal,
    contractor: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    total-budget: uint,
    escrow-balance: uint,
    milestone-count: uint,
    completed-milestones: uint,
    status: uint,
    created-at: uint,
    updated-at: uint,
    is-locked: bool
  }
)

;; Milestone storage
(define-map milestones
  { project-id: uint, milestone-id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 300),
    payment-amount: uint,
    status: uint,
    submitted-at: uint,
    verified-at: uint,
    paid-at: uint,
    verifier: (optional principal)
  }
)

;; Contractor registry
(define-map contractors
  { contractor: principal }
  {
    registered-at: uint,
    completed-projects: uint,
    total-earned: uint,
    reputation-score: uint,
    is-active: bool
  }
)

;; Project to contractor mapping
(define-map project-contractors
  { project-id: uint }
  { contractor: principal }
)

;; Escrow balances per project
(define-map project-escrow
  { project-id: uint }
  { balance: uint }
)

;; Dispute records
(define-map disputes
  { project-id: uint, milestone-id: uint }
  {
    initiator: principal,
    reason: (string-ascii 300),
    created-at: uint,
    resolved: bool,
    resolution: (optional (string-ascii 300))
  }
)

;; Payment history
(define-map payment-records
  { project-id: uint, milestone-id: uint }
  {
    amount: uint,
    recipient: principal,
    paid-at: uint,
    transaction-id: uint
  }
)

;; Private Functions

(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-percentage)) u100)
)

(define-private (calculate-net-payment (amount uint))
  (- amount (calculate-platform-fee amount))
)

(define-private (is-project-homeowner (project-id uint) (user principal))
  (match (map-get? projects { project-id: project-id })
    project (is-eq (get homeowner project) user)
    false
  )
)

(define-private (is-project-contractor (project-id uint) (user principal))
  (match (map-get? projects { project-id: project-id })
    project (is-eq (get contractor project) user)
    false
  )
)

(define-private (is-project-active (project-id uint))
  (match (map-get? projects { project-id: project-id })
    project (is-eq (get status project) status-active)
    false
  )
)

(define-private (update-project-status (project-id uint) (new-status uint))
  (match (map-get? projects { project-id: project-id })
    project
      (map-set projects
        { project-id: project-id }
        (merge project { 
          status: new-status,
          updated-at: burn-block-height
        })
      )
    false
  )
)

;; Public Functions

;; Register as a contractor
(define-public (register-contractor)
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-none (map-get? contractors { contractor: caller })) err-already-exists)
    (map-set contractors
      { contractor: caller }
      {
        registered-at: burn-block-height,
        completed-projects: u0,
        total-earned: u0,
        reputation-score: u100,
        is-active: true
      }
    )
    (ok true)
  )
)

;; Create a new renovation project
(define-public (create-project 
  (contractor principal)
  (title (string-ascii 100))
  (description (string-ascii 500))
  (total-budget uint)
  (milestone-count uint)
)
  (let
    (
      (project-id (+ (var-get project-nonce) u1))
      (caller tx-sender)
    )
    (asserts! (> total-budget u0) err-invalid-amount)
    (asserts! (> milestone-count u0) err-invalid-parameters)
    (asserts! (is-some (map-get? contractors { contractor: contractor })) err-not-found)
    
    (map-set projects
      { project-id: project-id }
      {
        homeowner: caller,
        contractor: contractor,
        title: title,
        description: description,
        total-budget: total-budget,
        escrow-balance: u0,
        milestone-count: milestone-count,
        completed-milestones: u0,
        status: status-pending,
        created-at: burn-block-height,
        updated-at: burn-block-height,
        is-locked: false
      }
    )
    
    (map-set project-contractors
      { project-id: project-id }
      { contractor: contractor }
    )
    
    (map-set project-escrow
      { project-id: project-id }
      { balance: u0 }
    )
    
    (var-set project-nonce project-id)
    (var-set total-projects (+ (var-get total-projects) u1))
    (ok project-id)
  )
)

;; Add milestone to a project
(define-public (add-milestone
  (project-id uint)
  (milestone-id uint)
  (title (string-ascii 100))
  (description (string-ascii 300))
  (payment-amount uint)
)
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
    )
    (asserts! (is-eq caller (get homeowner project)) err-unauthorized)
    (asserts! (> payment-amount u0) err-invalid-amount)
    (asserts! (is-none (map-get? milestones { project-id: project-id, milestone-id: milestone-id })) err-already-exists)
    (asserts! (<= milestone-id (get milestone-count project)) err-invalid-milestone)
    
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      {
        title: title,
        description: description,
        payment-amount: payment-amount,
        status: milestone-pending,
        submitted-at: u0,
        verified-at: u0,
        paid-at: u0,
        verifier: none
      }
    )
    (ok true)
  )
)

;; Deposit funds into project escrow
(define-public (deposit-to-escrow (project-id uint) (amount uint))
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (current-escrow (unwrap! (map-get? project-escrow { project-id: project-id }) err-not-found))
    )
    (asserts! (is-eq caller (get homeowner project)) err-unauthorized)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (not (get is-locked project)) err-project-locked)
    
    (try! (stx-transfer? amount caller (as-contract tx-sender)))
    
    (map-set project-escrow
      { project-id: project-id }
      { balance: (+ (get balance current-escrow) amount) }
    )
    
    (map-set projects
      { project-id: project-id }
      (merge project {
        escrow-balance: (+ (get escrow-balance project) amount),
        updated-at: burn-block-height
      })
    )
    
    (var-set total-escrow-amount (+ (var-get total-escrow-amount) amount))
    (ok true)
  )
)

;; Activate project after escrow is funded
(define-public (activate-project (project-id uint))
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
    )
    (asserts! (is-eq caller (get homeowner project)) err-unauthorized)
    (asserts! (is-eq (get status project) status-pending) err-invalid-status)
    (asserts! (>= (get escrow-balance project) (get total-budget project)) err-insufficient-funds)
    
    (ok (update-project-status project-id status-active))
  )
)

;; Contractor starts work on a milestone
(define-public (start-milestone (project-id uint) (milestone-id uint))
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) err-not-found))
    )
    (asserts! (is-eq caller (get contractor project)) err-unauthorized)
    (asserts! (is-project-active project-id) err-project-not-active)
    (asserts! (is-eq (get status milestone) milestone-pending) err-milestone-not-pending)
    
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone {
        status: milestone-in-progress
      })
    )
    (ok true)
  )
)

;; Contractor submits completed milestone
(define-public (submit-milestone (project-id uint) (milestone-id uint))
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) err-not-found))
    )
    (asserts! (is-eq caller (get contractor project)) err-unauthorized)
    (asserts! (is-project-active project-id) err-project-not-active)
    (asserts! (is-eq (get status milestone) milestone-in-progress) err-invalid-status)
    
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone {
        status: milestone-submitted,
        submitted-at: burn-block-height
      })
    )
    (ok true)
  )
)

;; Homeowner verifies milestone completion
(define-public (verify-milestone (project-id uint) (milestone-id uint) (approved bool))
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) err-not-found))
      (new-status (if approved milestone-verified milestone-rejected))
    )
    (asserts! (is-eq caller (get homeowner project)) err-unauthorized)
    (asserts! (is-eq (get status milestone) milestone-submitted) err-invalid-status)
    
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone {
        status: new-status,
        verified-at: burn-block-height,
        verifier: (some caller)
      })
    )
    
    (if approved
      (release-milestone-payment project-id milestone-id)
      (ok true)
    )
  )
)

;; Release payment for verified milestone
(define-private (release-milestone-payment (project-id uint) (milestone-id uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (milestone (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id }) err-not-found))
      (payment-amount (get payment-amount milestone))
      (platform-fee (calculate-platform-fee payment-amount))
      (net-payment (calculate-net-payment payment-amount))
      (contractor (get contractor project))
      (current-escrow (unwrap! (map-get? project-escrow { project-id: project-id }) err-not-found))
    )
    (asserts! (>= (get balance current-escrow) payment-amount) err-insufficient-funds)
    (asserts! (is-eq (get status milestone) milestone-verified) err-invalid-status)
    
    (try! (as-contract (stx-transfer? net-payment tx-sender contractor)))
    (try! (as-contract (stx-transfer? platform-fee tx-sender contract-owner)))
    
    (map-set project-escrow
      { project-id: project-id }
      { balance: (- (get balance current-escrow) payment-amount) }
    )
    
    (map-set projects
      { project-id: project-id }
      (merge project {
        escrow-balance: (- (get escrow-balance project) payment-amount),
        completed-milestones: (+ (get completed-milestones project) u1),
        updated-at: burn-block-height
      })
    )
    
    (map-set milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone {
        status: milestone-paid,
        paid-at: burn-block-height
      })
    )
    
    (map-set payment-records
      { project-id: project-id, milestone-id: milestone-id }
      {
        amount: net-payment,
        recipient: contractor,
        paid-at: burn-block-height,
        transaction-id: burn-block-height
      }
    )
    
    (match (map-get? contractors { contractor: contractor })
      contractor-data
        (map-set contractors
          { contractor: contractor }
          (merge contractor-data {
            total-earned: (+ (get total-earned contractor-data) net-payment),
            completed-projects: (+ (get completed-projects contractor-data) u1)
          })
        )
      true
    )
    
    (var-set total-escrow-amount (- (var-get total-escrow-amount) payment-amount))
    (ok true)
  )
)

;; Complete project after all milestones are done
(define-public (complete-project (project-id uint))
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
    )
    (asserts! (is-eq caller (get homeowner project)) err-unauthorized)
    (asserts! (is-eq (get status project) status-active) err-invalid-status)
    (asserts! (is-eq (get completed-milestones project) (get milestone-count project)) err-all-milestones-not-complete)
    
    (ok (update-project-status project-id status-completed))
  )
)

;; Pause project in case of issues
(define-public (pause-project (project-id uint))
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
    )
    (asserts! (is-eq caller (get homeowner project)) err-unauthorized)
    (asserts! (is-eq (get status project) status-active) err-invalid-status)
    
    (ok (update-project-status project-id status-paused))
  )
)

;; Resume paused project
(define-public (resume-project (project-id uint))
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
    )
    (asserts! (is-eq caller (get homeowner project)) err-unauthorized)
    (asserts! (is-eq (get status project) status-paused) err-invalid-status)
    
    (ok (update-project-status project-id status-active))
  )
)

;; Create dispute for a milestone
(define-public (create-dispute 
  (project-id uint) 
  (milestone-id uint) 
  (reason (string-ascii 300))
)
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
    )
    (asserts! (or 
      (is-eq caller (get homeowner project))
      (is-eq caller (get contractor project))
    ) err-unauthorized)
    
    (map-set disputes
      { project-id: project-id, milestone-id: milestone-id }
      {
        initiator: caller,
        reason: reason,
        created-at: burn-block-height,
        resolved: false,
        resolution: none
      }
    )
    
    (ok (update-project-status project-id status-disputed))
  )
)

;; Cancel project and return funds
(define-public (cancel-project (project-id uint))
  (let
    (
      (caller tx-sender)
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (current-escrow (unwrap! (map-get? project-escrow { project-id: project-id }) err-not-found))
      (refund-amount (get balance current-escrow))
    )
    (asserts! (is-eq caller (get homeowner project)) err-unauthorized)
    (asserts! (or 
      (is-eq (get status project) status-pending)
      (is-eq (get status project) status-paused)
    ) err-invalid-status)
    
    (if (> refund-amount u0)
      (begin
        (try! (as-contract (stx-transfer? refund-amount tx-sender (get homeowner project))))
        (map-set project-escrow
          { project-id: project-id }
          { balance: u0 }
        )
        (var-set total-escrow-amount (- (var-get total-escrow-amount) refund-amount))
      )
      true
    )
    
    (ok (update-project-status project-id status-cancelled))
  )
)

;; Read-only functions

(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

(define-read-only (get-milestone (project-id uint) (milestone-id uint))
  (map-get? milestones { project-id: project-id, milestone-id: milestone-id })
)

(define-read-only (get-contractor-info (contractor principal))
  (map-get? contractors { contractor: contractor })
)

(define-read-only (get-project-escrow-balance (project-id uint))
  (map-get? project-escrow { project-id: project-id })
)

(define-read-only (get-dispute (project-id uint) (milestone-id uint))
  (map-get? disputes { project-id: project-id, milestone-id: milestone-id })
)

(define-read-only (get-payment-record (project-id uint) (milestone-id uint))
  (map-get? payment-records { project-id: project-id, milestone-id: milestone-id })
)

(define-read-only (get-total-projects)
  (ok (var-get total-projects))
)

(define-read-only (get-total-escrow)
  (ok (var-get total-escrow-amount))
)

(define-read-only (get-platform-fee-rate)
  (ok (var-get platform-fee-percentage))
)

(define-read-only (calculate-fee (amount uint))
  (ok (calculate-platform-fee amount))
)

;; title: renovation-funding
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

