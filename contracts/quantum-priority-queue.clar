;; title: quantum-priority-queue
;; version: 1.0.0
;; summary: Priority queue with quantum superposition until deadline collapse
;; description: This contract manages task priorities that exist in superposition
;;              and only collapse into definite values when deadlines approach
;;              or when explicitly queried.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-enqueued (err u202))
(define-constant err-invalid-priority (err u203))
(define-constant err-queue-empty (err u204))
(define-constant err-unauthorized (err u205))

;; Priority states
(define-constant priority-superposed u0)
(define-constant priority-collapsed u1)

;; Priority levels (after collapse)
(define-constant priority-critical u4)
(define-constant priority-high u3)
(define-constant priority-medium u2)
(define-constant priority-low u1)

;; Data Variables
(define-data-var queue-size uint u0)
(define-data-var total-collapses uint u0)
(define-data-var next-queue-position uint u0)

;; Data Maps
(define-map queue-items
  { task-id: uint }
  {
    owner: principal,
    enqueued-at: uint,
    deadline: uint,
    priority-state: uint,
    base-priority: uint,
    collapsed-priority: (optional uint),
    collapse-timestamp: (optional uint),
    context-weight: uint,
    queue-position: uint,
    quantum-entropy: uint
  }
)

(define-map priority-history
  { task-id: uint, collapse-num: uint }
  {
    timestamp: uint,
    pre-collapse-state: uint,
    post-collapse-priority: uint,
    trigger: (string-ascii 64)
  }
)

(define-map user-context
  { user: principal }
  {
    active-tasks: uint,
    completed-tasks: uint,
    avg-completion-time: uint,
    focus-score: uint
  }
)

(define-map deadline-zones
  { task-id: uint }
  {
    zone-type: uint, ;; 1=safe, 2=warning, 3=critical, 4=overdue
    last-check: uint,
    time-to-deadline: uint
  }
)

;; Private Functions

(define-private (calculate-quantum-entropy (task-id uint) (base-priority uint) (current-block uint))
  (let
    (
      (block-factor (mod current-block u9973))
      (task-factor (mod (* task-id u997) u9973))
      (priority-factor (mod (* base-priority u499) u9973))
    )
    (mod (+ block-factor (+ task-factor priority-factor)) u10000)
  )
)

(define-private (get-deadline-zone (current-time uint) (deadline uint))
  (let
    (
      (time-remaining (if (> deadline current-time) (- deadline current-time) u0))
    )
    (if (is-eq time-remaining u0)
      u4 ;; overdue
      (if (<= time-remaining u1000)
        u3 ;; critical
        (if (<= time-remaining u10000)
          u2 ;; warning
          u1 ;; safe
        )
      )
    )
  )
)

(define-private (calculate-context-weight (user principal))
  (match (map-get? user-context { user: user })
    context
      (let
        (
          (active (get active-tasks context))
          (focus (get focus-score context))
        )
        (if (> active u10)
          u2 ;; high load, increase priority
          (if (> focus u7000)
            u3 ;; high focus, can handle more
            u1 ;; normal weight
          )
        )
      )
    u1 ;; default weight for new users
  )
)

(define-private (collapse-priority-from-superposition (base-priority uint) (deadline-zone uint) (context uint) (entropy uint))
  (let
    (
      (deadline-multiplier (if (is-eq deadline-zone u4) u4
                           (if (is-eq deadline-zone u3) u3
                           (if (is-eq deadline-zone u2) u2 u1))))
      (entropy-factor (/ (mod entropy u1000) u250)) ;; 0-4 range
      (weighted-priority (+ (* base-priority deadline-multiplier) entropy-factor))
    )
    (if (>= weighted-priority u10)
      priority-critical
      (if (>= weighted-priority u7)
        priority-high
        (if (>= weighted-priority u4)
          priority-medium
          priority-low
        )
      )
    )
  )
)

(define-private (update-user-context-on-enqueue (user principal))
  (let
    (
      (current-context (default-to
        { active-tasks: u0, completed-tasks: u0, avg-completion-time: u0, focus-score: u5000 }
        (map-get? user-context { user: user })
      ))
      (new-active (+ (get active-tasks current-context) u1))
    )
    (map-set user-context
      { user: user }
      (merge current-context { active-tasks: new-active })
    )
    true
  )
)

(define-private (update-deadline-zone-info (task-id uint) (current-time uint) (deadline uint))
  (let
    (
      (zone (get-deadline-zone current-time deadline))
      (time-remaining (if (> deadline current-time) (- deadline current-time) u0))
    )
    (map-set deadline-zones
      { task-id: task-id }
      {
        zone-type: zone,
        last-check: current-time,
        time-to-deadline: time-remaining
      }
    )
    zone
  )
)

;; Public Functions

(define-public (enqueue-task (task-id uint) (deadline uint) (base-priority uint))
  (let
    (
      (current-block stacks-block-height)
      (position (+ (var-get next-queue-position) u1))
      (entropy (calculate-quantum-entropy task-id base-priority current-block))
      (context-weight (calculate-context-weight tx-sender))
    )
    (asserts! (is-none (map-get? queue-items { task-id: task-id })) err-already-enqueued)
    (asserts! (and (>= base-priority u1) (<= base-priority u10)) err-invalid-priority)
    (asserts! (> deadline current-block) err-invalid-priority)
    
    (map-set queue-items
      { task-id: task-id }
      {
        owner: tx-sender,
        enqueued-at: current-block,
        deadline: deadline,
        priority-state: priority-superposed,
        base-priority: base-priority,
        collapsed-priority: none,
        collapse-timestamp: none,
        context-weight: context-weight,
        queue-position: position,
        quantum-entropy: entropy
      }
    )
    
    (update-deadline-zone-info task-id current-block deadline)
    (update-user-context-on-enqueue tx-sender)
    (var-set queue-size (+ (var-get queue-size) u1))
    (var-set next-queue-position position)
    (ok task-id)
  )
)

(define-public (collapse-priority (task-id uint) (trigger (string-ascii 64)))
  (let
    (
      (current-block stacks-block-height)
      (item (unwrap! (map-get? queue-items { task-id: task-id }) err-not-found))
      (deadline-zone (update-deadline-zone-info task-id current-block (get deadline item)))
      (collapsed-value (collapse-priority-from-superposition 
        (get base-priority item)
        deadline-zone
        (get context-weight item)
        (get quantum-entropy item)
      ))
      (collapse-count (var-get total-collapses))
    )
    ;; Record in history
    (map-set priority-history
      { task-id: task-id, collapse-num: collapse-count }
      {
        timestamp: current-block,
        pre-collapse-state: (get priority-state item),
        post-collapse-priority: collapsed-value,
        trigger: trigger
      }
    )
    
    ;; Update item with collapsed priority
    (map-set queue-items
      { task-id: task-id }
      (merge item {
        priority-state: priority-collapsed,
        collapsed-priority: (some collapsed-value),
        collapse-timestamp: (some current-block)
      })
    )
    
    (var-set total-collapses (+ collapse-count u1))
    (ok collapsed-value)
  )
)

(define-public (dequeue-task (task-id uint))
  (let
    (
      (item (unwrap! (map-get? queue-items { task-id: task-id }) err-not-found))
    )
    (asserts! (is-eq (get owner item) tx-sender) err-unauthorized)
    (map-delete queue-items { task-id: task-id })
    (map-delete deadline-zones { task-id: task-id })
    (var-set queue-size (- (var-get queue-size) u1))
    (ok true)
  )
)

(define-public (reset-to-superposition (task-id uint))
  (let
    (
      (item (unwrap! (map-get? queue-items { task-id: task-id }) err-not-found))
    )
    (asserts! (is-eq (get owner item) tx-sender) err-unauthorized)
    (map-set queue-items
      { task-id: task-id }
      (merge item {
        priority-state: priority-superposed,
        collapsed-priority: none,
        collapse-timestamp: none
      })
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-queue-item (task-id uint))
  (ok (map-get? queue-items { task-id: task-id }))
)

(define-read-only (get-priority (task-id uint))
  (match (map-get? queue-items { task-id: task-id })
    item
      (if (is-eq (get priority-state item) priority-collapsed)
        (ok (get collapsed-priority item))
        (ok none) ;; still in superposition
      )
    err-not-found
  )
)

(define-read-only (is-in-superposition (task-id uint))
  (match (map-get? queue-items { task-id: task-id })
    item (ok (is-eq (get priority-state item) priority-superposed))
    err-not-found
  )
)

(define-read-only (get-deadline-zone-info (task-id uint))
  (ok (map-get? deadline-zones { task-id: task-id }))
)

(define-read-only (get-user-context-info (user principal))
  (ok (map-get? user-context { user: user }))
)

(define-read-only (get-priority-history (task-id uint) (collapse-num uint))
  (ok (map-get? priority-history { task-id: task-id, collapse-num: collapse-num }))
)

(define-read-only (get-queue-size)
  (ok (var-get queue-size))
)

(define-read-only (get-total-collapses)
  (ok (var-get total-collapses))
)

(define-read-only (predict-priority (task-id uint))
  (let
    (
      (item (unwrap! (map-get? queue-items { task-id: task-id }) err-not-found))
      (deadline-zone (get-deadline-zone stacks-block-height (get deadline item)))
      (predicted (collapse-priority-from-superposition
        (get base-priority item)
        deadline-zone
        (get context-weight item)
        (get quantum-entropy item)
      ))
    )
    (ok predicted)
  )
)

