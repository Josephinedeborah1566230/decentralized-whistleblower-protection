;; Anonymous Evidence Submission Contract
;; Contract: anonymous-evidence-submission
;; Version: 1.0.0
;; Summary: Enables anonymous evidence submission with immutable timestamps,
;;          encryption metadata, dead-man switches, and secure messaging.
;; Note: No cross-contract calls or trait usage. Self-contained logic only.


;; ------------------------------
;; Constants and Types
;; ------------------------------
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-PARAMS (err u103))
(define-constant ERR-ALREADY-VERIFIED (err u104))
(define-constant ERR-NOT-PENDING (err u105))
(define-constant ERR-DMS-NOT-SET (err u106))
(define-constant ERR-DMS-NOT-READY (err u107))
(define-constant ERR-MSG-LIMIT (err u108))
(define-constant ERR-STATUS (err u109))

(define-constant MAX-MSG-LEN u256)
(define-constant MAX-NOTE-LEN u128)
(define-constant ZERO-ADDR 'SP000000000000000000002Q6VF78)

(define-constant STATUS-PENDING u0)
(define-constant STATUS-UNDER-REVIEW u1)
(define-constant STATUS-VERIFIED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-PUBLISHED u4)

;; evidence-type examples: 1=document, 2=audio, 3=video, 4=data-dump

;; Struct types encoded as tuples
;; submission: { submitter: principal, created-at: uint, evidence-type: uint, hash: (buff 32), key-hash: (buff 32), status: uint }
;; dms: { enabled: bool, submit-height: uint, delay: uint }
;; message: { idx: uint, from: principal, content-hash: (buff 32), note: (optional (string-utf8 128)), created-at: uint }

;; ------------------------------
;; Data Maps and Vars
;; ------------------------------

(define-data-var next-id uint u1)

(define-map submissions
  uint
  { submitter: principal,
    created-at: uint,
    evidence-type: uint,
    hash: (buff 32),
    key-hash: (buff 32),
    status: uint })

(define-map dead-man-switches
  uint
  { enabled: bool,
    submit-height: uint,
    delay: uint })

(define-map authorized-viewers
  { id: uint, viewer: principal }
  bool)

(define-map messages
  { id: uint, idx: uint }
  { from: principal,
    content-hash: (buff 32),
    note: (optional (string-utf8 128)),
    created-at: uint })

(define-map verification
  uint
  { is-verified: bool,
    verified-at: (optional uint),
    reason: (optional (string-utf8 128)) })

;; Message counter tracking per submission
;; Using individual maps since Clarity doesn't support nested data structures

;; ------------------------------
;; Helpers
;; ------------------------------


(define-map msg-counters uint uint)

(define-private (get-msg-index (id uint))
  (default-to u0 (map-get? msg-counters id)))

(define-private (inc-msg-index (id uint))
  (let ((cur (get-msg-index id)))
    (map-set msg-counters id (+ cur u1))
    (+ cur u1)))

(define-private (only-submitter (id uint))
  (let ((sub (map-get? submissions id)))
    (match sub
      s (if (is-eq tx-sender (get submitter s)) (ok true) ERR-NOT-AUTHORIZED)
      ERR-NOT-FOUND)))

(define-private (has-view-access (id uint) (who principal))
  (let ((sub (unwrap! (map-get? submissions id) false)))
    (if (is-eq who (get submitter sub))
        true
        (default-to false (map-get? authorized-viewers { id: id, viewer: who })))))

(define-private (ensure-status (id uint) (expected uint))
  (let ((s (unwrap! (map-get? submissions id) ERR-NOT-FOUND)))
    (if (is-eq (get status s) expected) (ok true) ERR-STATUS)))

;; ------------------------------
;; Public Functions
;; ------------------------------

(define-public (submit-evidence (evidence-type uint) (evidence-hash (buff 32)) (encryption-key-hash (buff 32)) (deadman-delay uint))
  (begin
    (asserts! (> evidence-type u0) ERR-INVALID-PARAMS)
    (asserts! (> deadman-delay u0) ERR-INVALID-PARAMS)
    (let ((id (var-get next-id))
          (now burn-block-height))
      (map-set submissions id { submitter: tx-sender,
                                created-at: now,
                                evidence-type: evidence-type,
                                hash: evidence-hash,
                                key-hash: encryption-key-hash,
                                status: STATUS-PENDING })
      (map-set dead-man-switches id { enabled: true,
                                      submit-height: now,
                                      delay: deadman-delay })
      (map-set verification id { is-verified: false,
                                 verified-at: none,
                                 reason: none })
      (var-set next-id (+ id u1))
      (ok id))))

(define-public (grant-view-access (id uint) (viewer principal))
  (begin
    (unwrap! (only-submitter id) ERR-NOT-AUTHORIZED)
    (asserts! (not (default-to false (map-get? authorized-viewers { id: id, viewer: viewer }))) ERR-ALREADY-EXISTS)
    (map-set authorized-viewers { id: id, viewer: viewer } true)
    (ok true)))

(define-public (revoke-view-access (id uint) (viewer principal))
  (begin
    (unwrap! (only-submitter id) ERR-NOT-AUTHORIZED)
    (map-delete authorized-viewers { id: id, viewer: viewer })
    (ok true)))

(define-public (update-status (id uint) (new-status uint) (note (optional (string-utf8 128))))
  (begin
    (unwrap! (only-submitter id) ERR-NOT-AUTHORIZED)
    (let ((sub (unwrap! (map-get? submissions id) ERR-NOT-FOUND)))
      (map-set submissions id { submitter: (get submitter sub),
                                created-at: (get created-at sub),
                                evidence-type: (get evidence-type sub),
                                hash: (get hash sub),
                                key-hash: (get key-hash sub),
                                status: new-status })
      (if (is-eq new-status STATUS-VERIFIED)
          (map-set verification id { is-verified: true, verified-at: (some burn-block-height), reason: note })
          (map-set verification id { is-verified: false, verified-at: none, reason: note }))
      (ok new-status))))

(define-public (send-secure-message (id uint) (content-hash (buff 32)) (note (optional (string-utf8 128))))
  (begin
    (asserts! (or (has-view-access id tx-sender) (is-eq tx-sender (get submitter (unwrap! (map-get? submissions id) ERR-NOT-FOUND)))) ERR-NOT-AUTHORIZED)
    (let ((idx (inc-msg-index id)))
      (map-set messages { id: id, idx: idx } { from: tx-sender,
                                               content-hash: content-hash,
                                               note: note,
                                               created-at: burn-block-height })
      (ok idx))))

(define-public (activate-dead-man-switch (id uint))
  (let ((dms (unwrap! (map-get? dead-man-switches id) ERR-NOT-FOUND))
        (sub (unwrap! (map-get? submissions id) ERR-NOT-FOUND)))
    (begin
      (asserts! (get enabled dms) ERR-DMS-NOT-SET)
      (asserts! (>= burn-block-height (+ (get submit-height dms) (get delay dms))) ERR-DMS-NOT-READY)
      (map-set submissions id { submitter: (get submitter sub),
                                created-at: (get created-at sub),
                                evidence-type: (get evidence-type sub),
                                hash: (get hash sub),
                                key-hash: (get key-hash sub),
                                status: STATUS-PUBLISHED })
      (ok STATUS-PUBLISHED))))

(define-public (disable-dead-man-switch (id uint))
  (begin
    (unwrap! (only-submitter id) ERR-NOT-AUTHORIZED)
    (let ((dms (unwrap! (map-get? dead-man-switches id) ERR-NOT-FOUND)))
      (map-set dead-man-switches id { enabled: false, submit-height: (get submit-height dms), delay: (get delay dms) })
      (ok true))))

(define-public (update-encryption-key (id uint) (new-key-hash (buff 32)))
  (begin
    (unwrap! (only-submitter id) ERR-NOT-AUTHORIZED)
    (let ((sub (unwrap! (map-get? submissions id) ERR-NOT-FOUND)))
      (map-set submissions id { submitter: (get submitter sub),
                                created-at: (get created-at sub),
                                evidence-type: (get evidence-type sub),
                                hash: (get hash sub),
                                key-hash: new-key-hash,
                                status: (get status sub) })
      (ok true))))

;; ------------------------------
;; Read-Only Functions
;; ------------------------------

(define-read-only (get-submission (id uint))
  (ok (map-get? submissions id)))

(define-read-only (get-status (id uint))
  (match (map-get? submissions id)
    s (ok (get status s))
    ERR-NOT-FOUND))

(define-read-only (get-verification (id uint))
  (ok (map-get? verification id)))

(define-read-only (get-dms (id uint))
  (ok (map-get? dead-man-switches id)))

(define-read-only (can-view (id uint) (who principal))
  (ok (has-view-access id who)))

(define-read-only (get-message (id uint) (idx uint))
  (ok (map-get? messages { id: id, idx: idx })))

(define-read-only (get-message-count (id uint))
  (ok (get-msg-index id)))
