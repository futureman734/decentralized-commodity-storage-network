;; title: storage-capacity-optimizer
;; version: 1.0.0
;; summary: Smart contract for optimizing commodity storage capacity across facilities
;; description: Manages storage facility registration, capacity tracking, reservations, and utilization optimization

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_FACILITY_NOT_FOUND (err u101))
(define-constant ERR_INSUFFICIENT_CAPACITY (err u102))
(define-constant ERR_RESERVATION_NOT_FOUND (err u103))
(define-constant ERR_INVALID_PARAMETERS (err u104))
(define-constant ERR_FACILITY_ALREADY_EXISTS (err u105))
(define-constant ERR_RESERVATION_EXPIRED (err u106))

;; Data Variables
(define-data-var next-facility-id uint u1)
(define-data-var next-reservation-id uint u1)
(define-data-var total-network-capacity uint u0)
(define-data-var total-reserved-capacity uint u0)

;; Data Maps
(define-map facilities
  { facility-id: (string-ascii 64) }
  {
    name: (string-ascii 128),
    owner: principal,
    total-capacity: uint,
    available-capacity: uint,
    commodity-type: (string-ascii 32),
    location: (string-ascii 128),
    created-at: uint,
    active: bool
  }
)

(define-map reservations
  { reservation-id: uint }
  {
    facility-id: (string-ascii 64),
    reserver: principal,
    capacity: uint,
    duration: uint,
    created-at: uint,
    expires-at: uint,
    active: bool
  }
)

(define-map facility-performance
  { facility-id: (string-ascii 64) }
  {
    utilization-rate: uint,
    total-reservations: uint,
    average-duration: uint,
    last-updated: uint
  }
)

(define-map user-reservations
  { user: principal, reservation-id: uint }
  { facility-id: (string-ascii 64), active: bool }
)

;; Public Functions

;; Register a new storage facility
(define-public (register-facility (facility-id (string-ascii 64)) (name (string-ascii 128)) (total-capacity uint) (commodity-type (string-ascii 32)) (location (string-ascii 128)))
  (begin
    (asserts! (> total-capacity u0) ERR_INVALID_PARAMETERS)
    (asserts! (is-none (map-get? facilities { facility-id: facility-id })) ERR_FACILITY_ALREADY_EXISTS)
    
    (map-set facilities
      { facility-id: facility-id }
      {
        name: name,
        owner: tx-sender,
        total-capacity: total-capacity,
        available-capacity: total-capacity,
        commodity-type: commodity-type,
        location: location,
        created-at: block-height,
        active: true
      }
    )
    
    (map-set facility-performance
      { facility-id: facility-id }
      {
        utilization-rate: u0,
        total-reservations: u0,
        average-duration: u0,
        last-updated: block-height
      }
    )
    
    (var-set total-network-capacity (+ (var-get total-network-capacity) total-capacity))
    (var-set next-facility-id (+ (var-get next-facility-id) u1))
    
    (ok facility-id)
  )
)

;; Reserve storage capacity
(define-public (reserve-capacity (facility-id (string-ascii 64)) (capacity uint) (duration uint))
  (let
    (
      (facility-data (unwrap! (map-get? facilities { facility-id: facility-id }) ERR_FACILITY_NOT_FOUND))
      (reservation-id (var-get next-reservation-id))
      (expires-at (+ block-height duration))
    )
    
    (asserts! (> capacity u0) ERR_INVALID_PARAMETERS)
    (asserts! (> duration u0) ERR_INVALID_PARAMETERS)
    (asserts! (>= (get available-capacity facility-data) capacity) ERR_INSUFFICIENT_CAPACITY)
    (asserts! (get active facility-data) ERR_FACILITY_NOT_FOUND)
    
    ;; Update facility available capacity
    (map-set facilities
      { facility-id: facility-id }
      (merge facility-data { available-capacity: (- (get available-capacity facility-data) capacity) })
    )
    
    ;; Create reservation
    (map-set reservations
      { reservation-id: reservation-id }
      {
        facility-id: facility-id,
        reserver: tx-sender,
        capacity: capacity,
        duration: duration,
        created-at: block-height,
        expires-at: expires-at,
        active: true
      }
    )
    
    ;; Track user reservation
    (map-set user-reservations
      { user: tx-sender, reservation-id: reservation-id }
      { facility-id: facility-id, active: true }
    )
    
    ;; Update performance metrics
    (let
      (
        (perf-data (default-to
          { utilization-rate: u0, total-reservations: u0, average-duration: u0, last-updated: block-height }
          (map-get? facility-performance { facility-id: facility-id })
        ))
      )
      (map-set facility-performance
        { facility-id: facility-id }
        (merge perf-data {
          total-reservations: (+ (get total-reservations perf-data) u1),
          last-updated: block-height
        })
      )
    )
    
    (var-set total-reserved-capacity (+ (var-get total-reserved-capacity) capacity))
    (var-set next-reservation-id (+ reservation-id u1))
    
    (ok reservation-id)
  )
)

;; Release capacity from expired or completed reservations
(define-public (release-capacity (reservation-id uint))
  (let
    (
      (reservation-data (unwrap! (map-get? reservations { reservation-id: reservation-id }) ERR_RESERVATION_NOT_FOUND))
      (facility-data (unwrap! (map-get? facilities { facility-id: (get facility-id reservation-data) }) ERR_FACILITY_NOT_FOUND))
    )
    
    (asserts! (or 
      (is-eq tx-sender (get reserver reservation-data))
      (is-eq tx-sender (get owner facility-data))
      (>= block-height (get expires-at reservation-data))
    ) ERR_NOT_AUTHORIZED)
    
    (asserts! (get active reservation-data) ERR_RESERVATION_NOT_FOUND)
    
    ;; Update facility available capacity
    (map-set facilities
      { facility-id: (get facility-id reservation-data) }
      (merge facility-data { available-capacity: (+ (get available-capacity facility-data) (get capacity reservation-data)) })
    )
    
    ;; Deactivate reservation
    (map-set reservations
      { reservation-id: reservation-id }
      (merge reservation-data { active: false })
    )
    
    ;; Update user reservation tracking
    (map-set user-reservations
      { user: (get reserver reservation-data), reservation-id: reservation-id }
      { facility-id: (get facility-id reservation-data), active: false }
    )
    
    (var-set total-reserved-capacity (- (var-get total-reserved-capacity) (get capacity reservation-data)))
    
    (ok true)
  )
)

;; Update facility capacity
(define-public (update-facility-capacity (facility-id (string-ascii 64)) (new-total-capacity uint))
  (let
    (
      (facility-data (unwrap! (map-get? facilities { facility-id: facility-id }) ERR_FACILITY_NOT_FOUND))
      (reserved-capacity (- (get total-capacity facility-data) (get available-capacity facility-data)))
    )
    
    (asserts! (is-eq tx-sender (get owner facility-data)) ERR_NOT_AUTHORIZED)
    (asserts! (>= new-total-capacity reserved-capacity) ERR_INVALID_PARAMETERS)
    
    (let
      (
        (old-capacity (get total-capacity facility-data))
        (new-available (- new-total-capacity reserved-capacity))
      )
      
      (map-set facilities
        { facility-id: facility-id }
        (merge facility-data {
          total-capacity: new-total-capacity,
          available-capacity: new-available
        })
      )
      
      (var-set total-network-capacity (+ (var-get total-network-capacity) (- new-total-capacity old-capacity)))
      
      (ok new-available)
    )
  )
)

;; Read-only Functions

;; Get facility information
(define-read-only (get-facility (facility-id (string-ascii 64)))
  (map-get? facilities { facility-id: facility-id })
)

;; Get reservation information
(define-read-only (get-reservation (reservation-id uint))
  (map-get? reservations { reservation-id: reservation-id })
)

;; Get facility performance metrics
(define-read-only (get-facility-performance (facility-id (string-ascii 64)))
  (map-get? facility-performance { facility-id: facility-id })
)

;; Get network capacity statistics
(define-read-only (get-network-stats)
  {
    total-capacity: (var-get total-network-capacity),
    reserved-capacity: (var-get total-reserved-capacity),
    available-capacity: (- (var-get total-network-capacity) (var-get total-reserved-capacity)),
    utilization-rate: (if (> (var-get total-network-capacity) u0)
      (/ (* (var-get total-reserved-capacity) u100) (var-get total-network-capacity))
      u0
    )
  }
)

;; Check if facility has sufficient capacity
(define-read-only (check-capacity-availability (facility-id (string-ascii 64)) (required-capacity uint))
  (match (map-get? facilities { facility-id: facility-id })
    facility-data (>= (get available-capacity facility-data) required-capacity)
    false
  )
)

;; Get user's active reservations count (simplified version)
(define-read-only (get-user-active-reservations (user principal))
  u0 ;; Simplified implementation - returns 0 for now
)

;; Private Functions

;; Helper function to get user reservation
(define-private (get-user-reservation (user principal) (reservation-id uint))
  { user: user, reservation-id: reservation-id }
)

;; Helper function to check if user reservation is active
(define-private (is-user-reservation-active (user-reservation { user: principal, reservation-id: uint }))
  (match (map-get? user-reservations user-reservation)
    reservation-info (get active reservation-info)
    false
  )
)

