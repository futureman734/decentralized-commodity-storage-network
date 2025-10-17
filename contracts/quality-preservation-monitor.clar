;; title: quality-preservation-monitor
;; version: 1.0.0
;; summary: Smart contract for monitoring commodity quality during storage
;; description: Tracks environmental conditions, preservation protocols, and ensures commodity integrity

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_BATCH_NOT_FOUND (err u201))
(define-constant ERR_INVALID_PARAMETERS (err u202))
(define-constant ERR_BATCH_ALREADY_EXISTS (err u203))
(define-constant ERR_QUALITY_BREACH (err u204))
(define-constant ERR_MONITORING_INACTIVE (err u205))
(define-constant ERR_PRESERVATION_FAILED (err u206))

;; Quality thresholds
(define-constant MAX_TEMPERATURE u30) ;; Celsius
(define-constant MIN_TEMPERATURE u0)
(define-constant MAX_HUMIDITY u70) ;; Percentage
(define-constant MIN_HUMIDITY u30)
(define-constant QUALITY_ALERT_THRESHOLD u3) ;; Number of consecutive breaches

;; Data Variables
(define-data-var next-batch-id uint u1)
(define-data-var next-alert-id uint u1)
(define-data-var total-monitored-batches uint u0)
(define-data-var total-quality-alerts uint u0)

;; Data Maps
(define-map commodity-batches
  { batch-id: (string-ascii 64) }
  {
    commodity-type: (string-ascii 32),
    owner: principal,
    facility-id: (string-ascii 64),
    quantity: uint,
    target-temperature: uint,
    target-humidity: uint,
    created-at: uint,
    monitoring-active: bool,
    quality-status: (string-ascii 16)
  }
)

(define-map quality-readings
  { batch-id: (string-ascii 64), reading-id: uint }
  {
    temperature: uint,
    humidity: uint,
    quality-score: uint,
    timestamp: uint,
    inspector: principal,
    notes: (string-ascii 256)
  }
)

(define-map preservation-protocols
  { batch-id: (string-ascii 64) }
  {
    protocol-type: (string-ascii 32),
    parameters: (string-ascii 256),
    last-applied: uint,
    effectiveness-score: uint,
    auto-adjust: bool
  }
)

(define-map quality-alerts
  { alert-id: uint }
  {
    batch-id: (string-ascii 64),
    alert-type: (string-ascii 32),
    severity: uint,
    message: (string-ascii 256),
    created-at: uint,
    resolved: bool,
    resolved-at: (optional uint)
  }
)

(define-map batch-statistics
  { batch-id: (string-ascii 64) }
  {
    total-readings: uint,
    average-temperature: uint,
    average-humidity: uint,
    quality-breach-count: uint,
    last-reading-time: uint
  }
)

;; Public Functions

;; Start monitoring a commodity batch
(define-public (start-monitoring (batch-id (string-ascii 64)) (commodity-type (string-ascii 32)) (facility-id (string-ascii 64)) (quantity uint) (target-temperature uint) (target-humidity uint))
  (begin
    (asserts! (> quantity u0) ERR_INVALID_PARAMETERS)
    (asserts! (and (>= target-temperature MIN_TEMPERATURE) (<= target-temperature MAX_TEMPERATURE)) ERR_INVALID_PARAMETERS)
    (asserts! (and (>= target-humidity MIN_HUMIDITY) (<= target-humidity MAX_HUMIDITY)) ERR_INVALID_PARAMETERS)
    (asserts! (is-none (map-get? commodity-batches { batch-id: batch-id })) ERR_BATCH_ALREADY_EXISTS)
    
    (map-set commodity-batches
      { batch-id: batch-id }
      {
        commodity-type: commodity-type,
        owner: tx-sender,
        facility-id: facility-id,
        quantity: quantity,
        target-temperature: target-temperature,
        target-humidity: target-humidity,
        created-at: block-height,
        monitoring-active: true,
        quality-status: "good"
      }
    )
    
    (map-set batch-statistics
      { batch-id: batch-id }
      {
        total-readings: u0,
        average-temperature: target-temperature,
        average-humidity: target-humidity,
        quality-breach-count: u0,
        last-reading-time: block-height
      }
    )
    
    (var-set total-monitored-batches (+ (var-get total-monitored-batches) u1))
    (var-set next-batch-id (+ (var-get next-batch-id) u1))
    
    (ok batch-id)
  )
)

;; Record quality check reading
(define-public (record-quality-check (batch-id (string-ascii 64)) (temperature uint) (humidity uint) (quality-score uint) (notes (string-ascii 256)))
  (let
    (
      (batch-data (unwrap! (map-get? commodity-batches { batch-id: batch-id }) ERR_BATCH_NOT_FOUND))
      (stats-data (unwrap! (map-get? batch-statistics { batch-id: batch-id }) ERR_BATCH_NOT_FOUND))
      (reading-id (+ (get total-readings stats-data) u1))
    )
    
    (asserts! (get monitoring-active batch-data) ERR_MONITORING_INACTIVE)
    (asserts! (and (<= quality-score u100) (>= quality-score u0)) ERR_INVALID_PARAMETERS)
    
    ;; Record the quality reading
    (map-set quality-readings
      { batch-id: batch-id, reading-id: reading-id }
      {
        temperature: temperature,
        humidity: humidity,
        quality-score: quality-score,
        timestamp: block-height,
        inspector: tx-sender,
        notes: notes
      }
    )
    
    ;; Update batch statistics
    (let
      (
        (new-total-readings (+ (get total-readings stats-data) u1))
        (new-avg-temp (/ (+ (* (get average-temperature stats-data) (get total-readings stats-data)) temperature) new-total-readings))
        (new-avg-humidity (/ (+ (* (get average-humidity stats-data) (get total-readings stats-data)) humidity) new-total-readings))
        (breach-count (if (or 
          (> temperature (+ (get target-temperature batch-data) u5))
          (< temperature (- (get target-temperature batch-data) u5))
          (> humidity (+ (get target-humidity batch-data) u10))
          (< humidity (- (get target-humidity batch-data) u10))
        ) (+ (get quality-breach-count stats-data) u1) (get quality-breach-count stats-data)))
      )
      
      (map-set batch-statistics
        { batch-id: batch-id }
        {
          total-readings: new-total-readings,
          average-temperature: new-avg-temp,
          average-humidity: new-avg-humidity,
          quality-breach-count: breach-count,
          last-reading-time: block-height
        }
      )
      
      ;; Check for quality alerts and update status
      (begin
        (if (>= breach-count QUALITY_ALERT_THRESHOLD)
          (unwrap! (create-quality-alert batch-id "environmental" u2 "Multiple environmental parameter breaches detected") ERR_QUALITY_BREACH)
          u0
        )
        
        ;; Update quality status
        (let
          (
            (new-status (if (< quality-score u50) "poor"
              (if (< quality-score u80) "fair" "good")
            ))
          )
          (map-set commodity-batches
            { batch-id: batch-id }
            (merge batch-data { quality-status: new-status })
          )
        )
      )
    )
    
    (ok reading-id)
  )
)

;; Set preservation protocol for a batch
(define-public (set-preservation-protocol (batch-id (string-ascii 64)) (protocol-type (string-ascii 32)) (parameters (string-ascii 256)) (auto-adjust bool))
  (let
    (
      (batch-data (unwrap! (map-get? commodity-batches { batch-id: batch-id }) ERR_BATCH_NOT_FOUND))
    )
    
    (asserts! (is-eq tx-sender (get owner batch-data)) ERR_NOT_AUTHORIZED)
    (asserts! (get monitoring-active batch-data) ERR_MONITORING_INACTIVE)
    
    (map-set preservation-protocols
      { batch-id: batch-id }
      {
        protocol-type: protocol-type,
        parameters: parameters,
        last-applied: block-height,
        effectiveness-score: u100,
        auto-adjust: auto-adjust
      }
    )
    
    (ok true)
  )
)

;; Create quality alert
(define-public (create-quality-alert (batch-id (string-ascii 64)) (alert-type (string-ascii 32)) (severity uint) (message (string-ascii 256)))
  (let
    (
      (batch-data (unwrap! (map-get? commodity-batches { batch-id: batch-id }) ERR_BATCH_NOT_FOUND))
      (alert-id (var-get next-alert-id))
    )
    
    (asserts! (get monitoring-active batch-data) ERR_MONITORING_INACTIVE)
    (asserts! (<= severity u5) ERR_INVALID_PARAMETERS)
    
    (map-set quality-alerts
      { alert-id: alert-id }
      {
        batch-id: batch-id,
        alert-type: alert-type,
        severity: severity,
        message: message,
        created-at: block-height,
        resolved: false,
        resolved-at: none
      }
    )
    
    (var-set total-quality-alerts (+ (var-get total-quality-alerts) u1))
    (var-set next-alert-id (+ alert-id u1))
    
    (ok alert-id)
  )
)

;; Resolve quality alert
(define-public (resolve-quality-alert (alert-id uint))
  (let
    (
      (alert-data (unwrap! (map-get? quality-alerts { alert-id: alert-id }) ERR_BATCH_NOT_FOUND))
      (batch-data (unwrap! (map-get? commodity-batches { batch-id: (get batch-id alert-data) }) ERR_BATCH_NOT_FOUND))
    )
    
    (asserts! (or
      (is-eq tx-sender (get owner batch-data))
      (is-eq tx-sender CONTRACT_OWNER)
    ) ERR_NOT_AUTHORIZED)
    
    (asserts! (not (get resolved alert-data)) ERR_INVALID_PARAMETERS)
    
    (map-set quality-alerts
      { alert-id: alert-id }
      (merge alert-data {
        resolved: true,
        resolved-at: (some block-height)
      })
    )
    
    (ok true)
  )
)

;; Stop monitoring a batch
(define-public (stop-monitoring (batch-id (string-ascii 64)))
  (let
    (
      (batch-data (unwrap! (map-get? commodity-batches { batch-id: batch-id }) ERR_BATCH_NOT_FOUND))
    )
    
    (asserts! (is-eq tx-sender (get owner batch-data)) ERR_NOT_AUTHORIZED)
    (asserts! (get monitoring-active batch-data) ERR_MONITORING_INACTIVE)
    
    (map-set commodity-batches
      { batch-id: batch-id }
      (merge batch-data { monitoring-active: false })
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get batch information
(define-read-only (get-batch (batch-id (string-ascii 64)))
  (map-get? commodity-batches { batch-id: batch-id })
)

;; Get quality reading
(define-read-only (get-quality-reading (batch-id (string-ascii 64)) (reading-id uint))
  (map-get? quality-readings { batch-id: batch-id, reading-id: reading-id })
)

;; Get preservation protocol
(define-read-only (get-preservation-protocol (batch-id (string-ascii 64)))
  (map-get? preservation-protocols { batch-id: batch-id })
)

;; Get batch statistics
(define-read-only (get-batch-statistics (batch-id (string-ascii 64)))
  (map-get? batch-statistics { batch-id: batch-id })
)

;; Get quality alert
(define-read-only (get-quality-alert (alert-id uint))
  (map-get? quality-alerts { alert-id: alert-id })
)

;; Get monitoring statistics
(define-read-only (get-monitoring-stats)
  {
    total-batches: (var-get total-monitored-batches),
    total-alerts: (var-get total-quality-alerts),
    next-batch-id: (var-get next-batch-id),
    next-alert-id: (var-get next-alert-id)
  }
)

;; Check if batch meets quality standards
(define-read-only (check-quality-compliance (batch-id (string-ascii 64)))
  (match (map-get? batch-statistics { batch-id: batch-id })
    stats-data {
      compliant: (< (get quality-breach-count stats-data) QUALITY_ALERT_THRESHOLD),
      breach-count: (get quality-breach-count stats-data),
      total-readings: (get total-readings stats-data)
    }
    { compliant: false, breach-count: u0, total-readings: u0 }
  )
)

;; Get quality trend for batch
(define-read-only (get-quality-trend (batch-id (string-ascii 64)))
  (match (map-get? batch-statistics { batch-id: batch-id })
    stats-data {
      average-temperature: (get average-temperature stats-data),
      average-humidity: (get average-humidity stats-data),
      total-readings: (get total-readings stats-data),
      last-reading: (get last-reading-time stats-data),
      quality-score: (if (< (get quality-breach-count stats-data) QUALITY_ALERT_THRESHOLD) u100 u50)
    }
    { average-temperature: u0, average-humidity: u0, total-readings: u0, last-reading: u0, quality-score: u0 }
  )
)

;; Private Functions

;; Calculate quality score based on environmental conditions
(define-private (calculate-quality-score (temperature uint) (humidity uint) (target-temp uint) (target-humidity uint))
  (let
    (
      (temp-deviation (if (> temperature target-temp) (- temperature target-temp) (- target-temp temperature)))
      (humidity-deviation (if (> humidity target-humidity) (- humidity target-humidity) (- target-humidity humidity)))
      (temp-score (if (<= temp-deviation u2) u50 (if (<= temp-deviation u5) u30 u10)))
      (humidity-score (if (<= humidity-deviation u5) u50 (if (<= humidity-deviation u10) u30 u10)))
    )
    (+ temp-score humidity-score)
  )
)

