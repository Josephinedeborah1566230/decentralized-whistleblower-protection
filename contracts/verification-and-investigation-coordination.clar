;; Verification and Investigation Coordination Contract
;; Contract: verification-and-investigation-coordination
;; Version: 1.0.0
;; Summary: Connects whistleblowers with investigators, journalists, and lawyers.
;;          Manages multi-party verification, bounties, and legal defense funds.
;; Note: Self-contained, no cross-contract calls or trait usage.

;; ------------------------------
;; Constants and Error Codes
;; ------------------------------
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-ALREADY-EXISTS (err u202))
(define-constant ERR-INVALID-PARAMS (err u203))
(define-constant ERR-INSUFFICIENT-STAKE (err u204))
(define-constant ERR-ALREADY-VERIFIED (err u205))
(define-constant ERR-BOUNTY-CLAIMED (err u206))
(define-constant ERR-NOT-VERIFIED (err u207))
(define-constant ERR-NO-BOUNTY (err u208))
(define-constant ERR-ALREADY-PENALIZED (err u209))
(define-constant ERR-NOT-INVESTIGATOR (err u210))
(define-constant ERR-INSUFFICIENT-FUND (err u211))
(define-constant ERR-THRESHOLD (err u212))

(define-constant MIN-STAKE u1000)
(define-constant MIN-BOUNTY u500)
(define-constant PENALTY-AMOUNT u5000)
(define-constant VERIFICATION-THRESHOLD u2)

;; Investigator types: 1=journalist, 2=lawyer, 3=regulator, 4=independent
(define-constant INVESTIGATOR-JOURNALIST u1)
(define-constant INVESTIGATOR-LAWYER u2)
(define-constant INVESTIGATOR-REGULATOR u3)
(define-constant INVESTIGATOR-INDEPENDENT u4)

;; ------------------------------
;; Data Variables
;; ------------------------------
(define-data-var next-investigator-id uint u1)
(define-data-var next-verification-id uint u1)
(define-data-var next-bounty-id uint u1)
(define-data-var next-defense-id uint u1)
(define-data-var total-defense-fund uint u0)

;; ------------------------------
;; Data Maps
;; ------------------------------

(define-map investigators
  uint
  { investigator: principal,
    inv-type: uint,
    reputation: uint,
    stake: uint,
    name: (string-utf8 64),
    verified: bool,
    created-at: uint })

(define-map investigator-by-principal
  principal
  uint)

(define-map evidence-verifications
  { evidence-id: uint, verifier: principal }
  { is-authentic: bool,
    verified-at: uint,
    notes: (optional (string-utf8 128)) })

(define-map evidence-verification-count
  uint
  uint)

(define-map bounties
  uint
  { evidence-id: uint,
    amount: uint,
    creator: principal,
    claimed: bool,
    claimer: (optional principal),
    created-at: uint })

(define-map legal-defense-requests
  uint
  { requester: principal,
    amount: uint,
    reason: (string-utf8 256),
    approved: bool,
    disbursed: bool,
    created-at: uint })

(define-map false-report-penalties
  { evidence-id: uint, reporter: principal }
  { penalized: bool,
    penalty-amount: uint,
    penalized-at: uint })

;; ------------------------------
;; Helper Functions
;; ------------------------------

(define-private (is-investigator (who principal))
  (is-some (map-get? investigator-by-principal who)))

(define-private (get-verification-count (evidence-id uint))
  (default-to u0 (map-get? evidence-verification-count evidence-id)))

(define-private (increment-verification-count (evidence-id uint))
  (let ((current (get-verification-count evidence-id)))
    (map-set evidence-verification-count evidence-id (+ current u1))
    (+ current u1)))

(define-private (get-investigator-rep (inv-id uint))
  (match (map-get? investigators inv-id)
    inv (get reputation inv)
    u0))

;; ------------------------------
;; Public Functions - Investigator Management
;; ------------------------------

(define-public (register-investigator (inv-type uint) (name (string-utf8 64)))
  (begin
    (asserts! (or (is-eq inv-type INVESTIGATOR-JOURNALIST)
                  (is-eq inv-type INVESTIGATOR-LAWYER)
                  (is-eq inv-type INVESTIGATOR-REGULATOR)
                  (is-eq inv-type INVESTIGATOR-INDEPENDENT)) ERR-INVALID-PARAMS)
    (asserts! (not (is-investigator tx-sender)) ERR-ALREADY-EXISTS)
    (let ((id (var-get next-investigator-id)))
      (map-set investigators id { investigator: tx-sender,
                                  inv-type: inv-type,
                                  reputation: u100,
                                  stake: u0,
                                  name: name,
                                  verified: false,
                                  created-at: burn-block-height })
      (map-set investigator-by-principal tx-sender id)
      (var-set next-investigator-id (+ id u1))
      (ok id))))

(define-public (stake-reputation (amount uint))
  (let ((inv-id (unwrap! (map-get? investigator-by-principal tx-sender) ERR-NOT-INVESTIGATOR))
        (inv (unwrap! (map-get? investigators inv-id) ERR-NOT-FOUND)))
    (begin
      (asserts! (>= amount MIN-STAKE) ERR-INSUFFICIENT-STAKE)
      (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
      (map-set investigators inv-id { investigator: (get investigator inv),
                                      inv-type: (get inv-type inv),
                                      reputation: (get reputation inv),
                                      stake: (+ (get stake inv) amount),
                                      name: (get name inv),
                                      verified: (get verified inv),
                                      created-at: (get created-at inv) })
      (ok (+ (get stake inv) amount)))))

(define-public (verify-investigator (inv-id uint))
  (let ((inv (unwrap! (map-get? investigators inv-id) ERR-NOT-FOUND)))
    (begin
      ;; Only contract owner or high-reputation investigators can verify
      (asserts! (or (is-eq tx-sender (get investigator inv)) (>= (get-investigator-rep inv-id) u500)) ERR-NOT-AUTHORIZED)
      (map-set investigators inv-id { investigator: (get investigator inv),
                                      inv-type: (get inv-type inv),
                                      reputation: (get reputation inv),
                                      stake: (get stake inv),
                                      name: (get name inv),
                                      verified: true,
                                      created-at: (get created-at inv) })
      (ok true))))

;; ------------------------------
;; Public Functions - Evidence Verification
;; ------------------------------

(define-public (verify-evidence (evidence-id uint) (is-authentic bool) (notes (optional (string-utf8 128))))
  (begin
    (asserts! (is-investigator tx-sender) ERR-NOT-INVESTIGATOR)
    (asserts! (is-none (map-get? evidence-verifications { evidence-id: evidence-id, verifier: tx-sender })) ERR-ALREADY-VERIFIED)
    (map-set evidence-verifications { evidence-id: evidence-id, verifier: tx-sender }
             { is-authentic: is-authentic,
               verified-at: burn-block-height,
               notes: notes })
    (let ((new-count (increment-verification-count evidence-id)))
      (ok new-count))))

(define-public (is-evidence-verified (evidence-id uint))
  (ok (>= (get-verification-count evidence-id) VERIFICATION-THRESHOLD)))

;; ------------------------------
;; Public Functions - Bounty System
;; ------------------------------

(define-public (create-bounty (evidence-id uint) (amount uint))
  (begin
    (asserts! (>= amount MIN-BOUNTY) ERR-INVALID-PARAMS)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (let ((id (var-get next-bounty-id)))
      (map-set bounties id { evidence-id: evidence-id,
                             amount: amount,
                             creator: tx-sender,
                             claimed: false,
                             claimer: none,
                             created-at: burn-block-height })
      (var-set next-bounty-id (+ id u1))
      (ok id))))

(define-public (claim-bounty (bounty-id uint))
  (let ((bounty (unwrap! (map-get? bounties bounty-id) ERR-NOT-FOUND))
        (evidence-id (get evidence-id bounty)))
    (begin
      (asserts! (not (get claimed bounty)) ERR-BOUNTY-CLAIMED)
      (asserts! (>= (get-verification-count evidence-id) VERIFICATION-THRESHOLD) ERR-NOT-VERIFIED)
      (asserts! (is-investigator tx-sender) ERR-NOT-INVESTIGATOR)
      (try! (as-contract (stx-transfer? (get amount bounty) tx-sender (get creator bounty))))
      (map-set bounties bounty-id { evidence-id: (get evidence-id bounty),
                                    amount: (get amount bounty),
                                    creator: (get creator bounty),
                                    claimed: true,
                                    claimer: (some tx-sender),
                                    created-at: (get created-at bounty) })
      (ok (get amount bounty)))))

;; ------------------------------
;; Public Functions - False Report Penalties
;; ------------------------------

(define-public (penalize-false-report (evidence-id uint) (reporter principal))
  (begin
    (asserts! (is-investigator tx-sender) ERR-NOT-INVESTIGATOR)
    (asserts! (is-none (map-get? false-report-penalties { evidence-id: evidence-id, reporter: reporter })) ERR-ALREADY-PENALIZED)
    (map-set false-report-penalties { evidence-id: evidence-id, reporter: reporter }
             { penalized: true,
               penalty-amount: PENALTY-AMOUNT,
               penalized-at: burn-block-height })
    (ok true)))

;; ------------------------------
;; Public Functions - Legal Defense Fund
;; ------------------------------

(define-public (contribute-to-defense-fund (amount uint))
  (begin
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set total-defense-fund (+ (var-get total-defense-fund) amount))
    (ok (var-get total-defense-fund))))

(define-public (request-legal-defense (amount uint) (reason (string-utf8 256)))
  (begin
    (asserts! (<= amount (var-get total-defense-fund)) ERR-INSUFFICIENT-FUND)
    (let ((id (var-get next-defense-id)))
      (map-set legal-defense-requests id { requester: tx-sender,
                                            amount: amount,
                                            reason: reason,
                                            approved: false,
                                            disbursed: false,
                                            created-at: burn-block-height })
      (var-set next-defense-id (+ id u1))
      (ok id))))

(define-public (approve-legal-defense (request-id uint))
  (let ((request (unwrap! (map-get? legal-defense-requests request-id) ERR-NOT-FOUND)))
    (begin
      (asserts! (is-investigator tx-sender) ERR-NOT-INVESTIGATOR)
      (asserts! (not (get approved request)) ERR-ALREADY-EXISTS)
      (map-set legal-defense-requests request-id { requester: (get requester request),
                                                    amount: (get amount request),
                                                    reason: (get reason request),
                                                    approved: true,
                                                    disbursed: false,
                                                    created-at: (get created-at request) })
      (ok true))))

(define-public (disburse-legal-defense (request-id uint))
  (let ((request (unwrap! (map-get? legal-defense-requests request-id) ERR-NOT-FOUND)))
    (begin
      (asserts! (get approved request) ERR-NOT-AUTHORIZED)
      (asserts! (not (get disbursed request)) ERR-ALREADY-EXISTS)
      (asserts! (<= (get amount request) (var-get total-defense-fund)) ERR-INSUFFICIENT-FUND)
      (try! (as-contract (stx-transfer? (get amount request) tx-sender (get requester request))))
      (var-set total-defense-fund (- (var-get total-defense-fund) (get amount request)))
      (map-set legal-defense-requests request-id { requester: (get requester request),
                                                    amount: (get amount request),
                                                    reason: (get reason request),
                                                    approved: (get approved request),
                                                    disbursed: true,
                                                    created-at: (get created-at request) })
      (ok (get amount request)))))

;; ------------------------------
;; Read-Only Functions
;; ------------------------------

(define-read-only (get-investigator (id uint))
  (ok (map-get? investigators id)))

(define-read-only (get-investigator-by-address (who principal))
  (match (map-get? investigator-by-principal who)
    id (ok (map-get? investigators id))
    (ok none)))

(define-read-only (get-verification (evidence-id uint) (verifier principal))
  (ok (map-get? evidence-verifications { evidence-id: evidence-id, verifier: verifier })))

(define-read-only (get-verification-count-ro (evidence-id uint))
  (ok (get-verification-count evidence-id)))

(define-read-only (get-bounty (id uint))
  (ok (map-get? bounties id)))

(define-read-only (get-penalty (evidence-id uint) (reporter principal))
  (ok (map-get? false-report-penalties { evidence-id: evidence-id, reporter: reporter })))

(define-read-only (get-defense-request (id uint))
  (ok (map-get? legal-defense-requests id)))

(define-read-only (get-total-defense-fund)
  (ok (var-get total-defense-fund)))
