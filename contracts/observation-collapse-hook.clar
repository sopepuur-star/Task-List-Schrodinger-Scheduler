;; title: observation-collapse-hook
;; version: 1.0.0
;; summary: Manages quantum task state that collapses upon observation
;; description: This contract implements the observation collapse mechanism
;;              where tasks exist in superposition until observed, then
;;              collapse into a definite completion state.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-observed (err u102))
(define-constant err-invalid-task (err u103))
(define-constant err-unauthorized (err u104))

;; Task states
(define-constant state-superposition u0)
(define-constant state-collapsed-complete u1)
(define-constant state-collapsed-incomplete u2)

;; Data Variables
(define-data-var task-counter uint u0)
(define-data-var total-observations uint u0)
(define-data-var global-completion-rate uint u5000) ;; starts at 50%

;; Data Maps
(define-map tasks
  { task-id: uint }
  {
    owner: principal,
    title: (string-ascii 256),
    created-at: uint,
    deadline: uint,
    state: uint,
    collapsed-at: (optional uint),
    observation-count: uint,
    quantum-seed: uint
  }
)

(define-map user-momentum
  { user: principal }
  {
    completed-tasks: uint,
    total-observations: uint,
    last-observation: uint,
    momentum-score: uint
  }
)

(define-map observation-history
  { task-id: uint, observation-num: uint }
  {
    observer: principal,
    timestamp: uint,
    pre-collapse-entropy: uint,
    result-state: uint
  }
)

;; Private Functions

(define-private (calculate-entropy (task-id uint) (current-time uint))
  (let
    (
      (task (unwrap! (map-get? tasks { task-id: task-id }) u0))
      (time-elapsed (- current-time (get created-at task)))
      (time-to-deadline (- (get deadline task) current-time))
      (quantum-factor (get quantum-seed task))
    )
    ;; Complex entropy calculation based on multiple factors
    (+ 
      (mod (* quantum-factor time-elapsed) u10000)
      (mod time-to-deadline u3000)
      (mod (var-get total-observations) u5000)
    )
  )
)

(define-private (get-user-momentum-score (user principal))
  (match (map-get? user-momentum { user: user })
    momentum-data (get momentum-score momentum-data)
    u5000 ;; default 50% momentum for new users
  )
)

(define-private (update-user-momentum (user principal) (completed bool) (current-block uint))
  (let
    (
      (current-momentum (default-to 
        { completed-tasks: u0, total-observations: u0, last-observation: u0, momentum-score: u5000 }
        (map-get? user-momentum { user: user })
      ))
      (new-completed (if completed 
        (+ (get completed-tasks current-momentum) u1)
        (get completed-tasks current-momentum)
      ))
      (new-total (+ (get total-observations current-momentum) u1))
      (new-score (if (> new-total u0)
        (/ (* new-completed u10000) new-total)
        u5000
      ))
    )
    (map-set user-momentum
      { user: user }
      {
        completed-tasks: new-completed,
        total-observations: new-total,
        last-observation: current-block,
        momentum-score: new-score
      }
    )
    true
  )
)

(define-private (collapse-wave-function (entropy uint) (momentum uint) (deadline-pressure uint))
  (let
    (
      (random-factor (mod entropy u10000))
      (momentum-weight (/ momentum u2)) ;; 50% weight
      (deadline-weight (/ deadline-pressure u4)) ;; 25% weight
      (random-weight (/ random-factor u4)) ;; 25% weight
      (collapse-probability (+ momentum-weight (+ deadline-weight random-weight)))
    )
    (if (> collapse-probability u5000)
      state-collapsed-complete
      state-collapsed-incomplete
    )
  )
)

(define-private (calculate-deadline-pressure (current-time uint) (deadline uint))
  (let
    (
      (time-remaining (if (> deadline current-time) (- deadline current-time) u0))
    )
    (if (<= time-remaining u1000)
      u10000 ;; Maximum pressure when deadline is very close
      (if (<= time-remaining u10000)
        u7500 ;; High pressure
        (if (<= time-remaining u100000)
          u5000 ;; Medium pressure
          u2500 ;; Low pressure
        )
      )
    )
  )
)

;; Public Functions

(define-public (create-task (title (string-ascii 256)) (deadline uint))
  (let
    (
      (current-block stacks-block-height)
      (new-task-id (+ (var-get task-counter) u1))
      (quantum-seed (mod (+ current-block (* (var-get task-counter) u997)) u999983))
    )
    (asserts! (> deadline current-block) err-invalid-task)
    (map-set tasks
      { task-id: new-task-id }
      {
        owner: tx-sender,
        title: title,
        created-at: current-block,
        deadline: deadline,
        state: state-superposition,
        collapsed-at: none,
        observation-count: u0,
        quantum-seed: quantum-seed
      }
    )
    (var-set task-counter new-task-id)
    (ok new-task-id)
  )
)

(define-public (observe-task (task-id uint))
  (let
    (
      (task (unwrap! (map-get? tasks { task-id: task-id }) err-not-found))
      (current-time stacks-block-height)
      (entropy (calculate-entropy task-id current-time))
      (momentum (get-user-momentum-score tx-sender))
      (deadline-pressure (calculate-deadline-pressure current-time (get deadline task)))
      (collapsed-state (collapse-wave-function entropy momentum deadline-pressure))
      (observation-num (+ (get observation-count task) u1))
    )
    ;; Verify task is in superposition
    (asserts! (is-eq (get state task) state-superposition) err-already-observed)
    
    ;; Record observation in history
    (map-set observation-history
      { task-id: task-id, observation-num: observation-num }
      {
        observer: tx-sender,
        timestamp: current-time,
        pre-collapse-entropy: entropy,
        result-state: collapsed-state
      }
    )
    
    ;; Update task with collapsed state
    (map-set tasks
      { task-id: task-id }
      (merge task {
        state: collapsed-state,
        collapsed-at: (some current-time),
        observation-count: observation-num
      })
    )
    
    ;; Update user momentum
    (update-user-momentum tx-sender (is-eq collapsed-state state-collapsed-complete) current-time)
    
    ;; Update global observations counter
    (var-set total-observations (+ (var-get total-observations) u1))
    
    (ok collapsed-state)
  )
)

(define-public (reset-task-to-superposition (task-id uint))
  (let
    (
      (task (unwrap! (map-get? tasks { task-id: task-id }) err-not-found))
    )
    (asserts! (is-eq (get owner task) tx-sender) err-unauthorized)
    (map-set tasks
      { task-id: task-id }
      (merge task {
        state: state-superposition,
        collapsed-at: none
      })
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-task (task-id uint))
  (ok (map-get? tasks { task-id: task-id }))
)

(define-read-only (get-task-state (task-id uint))
  (ok (get state (unwrap! (map-get? tasks { task-id: task-id }) err-not-found)))
)

(define-read-only (is-in-superposition (task-id uint))
  (match (map-get? tasks { task-id: task-id })
    task (ok (is-eq (get state task) state-superposition))
    err-not-found
  )
)

(define-read-only (get-user-stats (user principal))
  (ok (map-get? user-momentum { user: user }))
)

(define-read-only (get-observation-record (task-id uint) (observation-num uint))
  (ok (map-get? observation-history { task-id: task-id, observation-num: observation-num }))
)

(define-read-only (get-total-observations)
  (ok (var-get total-observations))
)

(define-read-only (get-task-count)
  (ok (var-get task-counter))
)

(define-read-only (predict-collapse-probability (task-id uint))
  (let
    (
      (task (unwrap! (map-get? tasks { task-id: task-id }) err-not-found))
      (entropy (calculate-entropy task-id stacks-block-height))
      (momentum (get-user-momentum-score tx-sender))
      (deadline-pressure (calculate-deadline-pressure stacks-block-height (get deadline task)))
      (random-factor (mod entropy u10000))
      (momentum-weight (/ momentum u2))
      (deadline-weight (/ deadline-pressure u4))
      (random-weight (/ random-factor u4))
      (probability (+ momentum-weight (+ deadline-weight random-weight)))
    )
    (ok probability)
  )
)

