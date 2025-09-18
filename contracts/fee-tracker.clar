;; title: fee-tracker
;; version: 1.0.0
;; summary: Comprehensive fee tracking and analytics for remittance transactions
;; description: Tracks transaction fees, provides analytics, optimization recommendations,
;;              and maintains detailed fee history for all cross-border transfers

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-INVALID-TRANSFER-ID (err u201))
(define-constant ERR-FEE-ALREADY-RECORDED (err u202))
(define-constant ERR-INVALID-CORRIDOR (err u203))
(define-constant ERR-INVALID-AMOUNT (err u204))
(define-constant ERR-SYSTEM-PAUSED (err u205))
(define-constant ERR-INVALID-PERIOD (err u206))
(define-constant ERR-NO-DATA_AVAILABLE (err u207))

;; Fee optimization thresholds
(define-constant HIGH-FEE-THRESHOLD u500) ;; 5% in basis points
(define-constant VOLUME-DISCOUNT-THRESHOLD u100000000) ;; 100 STX volume threshold
(define-constant FREQUENT-USER-THRESHOLD u10) ;; 10 transactions per month
(define-constant OPTIMAL-FEE-TARGET u300) ;; 3% target fee rate

;; Time periods for analytics (in blocks)
(define-constant DAILY-BLOCKS u144) ;; ~24 hours
(define-constant WEEKLY-BLOCKS u1008) ;; ~7 days  
(define-constant MONTHLY-BLOCKS u4320) ;; ~30 days

;; Data Variables
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var system-paused bool false)
(define-data-var fee-record-counter uint u0)
(define-data-var total-fees-tracked uint u0)
(define-data-var total-transactions-tracked uint u0)
(define-data-var optimization-recommendations-count uint u0)

;; Data Maps
;; Individual fee records
(define-map fee-records uint {
    transfer-id: uint,
    sender: principal,
    recipient: principal,
    source-currency: uint,
    target-currency: uint,
    amount: uint,
    base-fee: uint,
    network-fee: uint,
    exchange-fee: uint,
    total-fee: uint,
    fee-percentage: uint, ;; Scaled by 10000 (basis points)
    recorded-at: uint
})

;; Corridor-specific fee statistics (source-currency -> target-currency)
(define-map corridor-stats { source: uint, target: uint } {
    transaction-count: uint,
    total-volume: uint,
    total-fees: uint,
    avg-fee-percentage: uint,
    min-fee: uint,
    max-fee: uint,
    last-updated: uint
})

;; User fee analytics
(define-map user-fee-stats principal {
    total-transactions: uint,
    total-volume: uint,
    total-fees-paid: uint,
    avg-fee-percentage: uint,
    last-transaction: uint,
    discount-eligible: bool,
    optimization-score: uint
})

;; Time-based fee analytics
(define-map time-based-stats uint { ;; block-height bucket
    period-start: uint,
    period-end: uint,
    transaction-count: uint,
    total-volume: uint,
    total-fees: uint,
    avg-fee-percentage: uint,
    unique-users: uint
})

;; Fee optimization recommendations
(define-map optimization-recommendations uint {
    user: principal,
    recommendation-type: (string-ascii 50),
    potential-savings: uint,
    recommendation-text: (string-ascii 200),
    created-at: uint,
    is-active: bool
})

;; Currency-specific fee benchmarks
(define-map currency-benchmarks uint {
    currency-code: uint,
    benchmark-fee-bp: uint,
    market-avg-fee-bp: uint,
    competitive-fee-bp: uint,
    last-updated: uint
})

;; Read-Only Functions

;; Get contract admin
(define-read-only (get-admin)
    (var-get contract-admin)
)

;; Check if system is paused
(define-read-only (is-system-paused)
    (var-get system-paused)
)

;; Get fee record counter
(define-read-only (get-fee-record-counter)
    (var-get fee-record-counter)
)

;; Get total fees tracked
(define-read-only (get-total-fees-tracked)
    (var-get total-fees-tracked)
)

;; Get total transactions tracked
(define-read-only (get-total-transactions-tracked)
    (var-get total-transactions-tracked)
)

;; Get fee record
(define-read-only (get-fee-record (record-id uint))
    (map-get? fee-records record-id)
)

;; Get corridor statistics
(define-read-only (get-corridor-stats (source-currency uint) (target-currency uint))
    (map-get? corridor-stats { source: source-currency, target: target-currency })
)

;; Get user fee statistics
(define-read-only (get-user-fee-stats (user principal))
    (map-get? user-fee-stats user)
)

;; Get time-based statistics
(define-read-only (get-time-based-stats (period-bucket uint))
    (map-get? time-based-stats period-bucket)
)

;; Get optimization recommendation
(define-read-only (get-optimization-recommendation (recommendation-id uint))
    (map-get? optimization-recommendations recommendation-id)
)

;; Get currency benchmark
(define-read-only (get-currency-benchmark (currency uint))
    (map-get? currency-benchmarks currency)
)

;; Calculate fee percentage (in basis points)
(define-read-only (calculate-fee-percentage (fee uint) (amount uint))
    (if (> amount u0)
        (/ (* fee u10000) amount)
        u0
    )
)

;; Get period bucket for time-based analytics
(define-read-only (get-period-bucket (block-number uint) (period-type uint))
    (let (
        (period-size (if (is-eq period-type u1) 
                        DAILY-BLOCKS
                        (if (is-eq period-type u2) 
                            WEEKLY-BLOCKS 
                            MONTHLY-BLOCKS)))
    )
        (/ block-number period-size)
    )
)

;; Check if user qualifies for volume discount
(define-read-only (qualifies-for-volume-discount (user principal))
    (match (map-get? user-fee-stats user)
        stats (>= (get total-volume stats) VOLUME-DISCOUNT-THRESHOLD)
        false
    )
)

;; Check if user is frequent user
(define-read-only (is-frequent-user (user principal))
    (match (map-get? user-fee-stats user)
        stats (and 
                (>= (get total-transactions stats) FREQUENT-USER-THRESHOLD)
                (<= (- burn-block-height (get last-transaction stats)) MONTHLY-BLOCKS))
        false
    )
)

;; Private Functions

;; Update corridor statistics
(define-private (update-corridor-stats (source uint) (target uint) (volume uint) (fee uint))
    (let (
        (current-stats (default-to 
            { transaction-count: u0, total-volume: u0, total-fees: u0, 
              avg-fee-percentage: u0, min-fee: fee, max-fee: fee, last-updated: burn-block-height }
            (map-get? corridor-stats { source: source, target: target })
        ))
        (new-count (+ (get transaction-count current-stats) u1))
        (new-volume (+ (get total-volume current-stats) volume))
        (new-total-fees (+ (get total-fees current-stats) fee))
        (new-avg-percentage (if (> new-volume u0) (/ (* new-total-fees u10000) new-volume) u0))
        (new-min-fee (if (< fee (get min-fee current-stats)) fee (get min-fee current-stats)))
        (new-max-fee (if (> fee (get max-fee current-stats)) fee (get max-fee current-stats)))
    )
        (map-set corridor-stats { source: source, target: target } {
            transaction-count: new-count,
            total-volume: new-volume,
            total-fees: new-total-fees,
            avg-fee-percentage: new-avg-percentage,
            min-fee: new-min-fee,
            max-fee: new-max-fee,
            last-updated: burn-block-height
        })
    )
)

;; Update user statistics
(define-private (update-user-stats (user principal) (volume uint) (fee uint))
    (let (
        (current-stats (default-to 
            { total-transactions: u0, total-volume: u0, total-fees-paid: u0, 
              avg-fee-percentage: u0, last-transaction: u0, discount-eligible: false, optimization-score: u50 }
            (map-get? user-fee-stats user)
        ))
        (new-count (+ (get total-transactions current-stats) u1))
        (new-volume (+ (get total-volume current-stats) volume))
        (new-total-fees (+ (get total-fees-paid current-stats) fee))
        (new-avg-percentage (if (> new-volume u0) (/ (* new-total-fees u10000) new-volume) u0))
        (discount-eligible (>= new-volume VOLUME-DISCOUNT-THRESHOLD))
        (optimization-score (calculate-optimization-score new-count new-volume new-avg-percentage))
    )
        (map-set user-fee-stats user {
            total-transactions: new-count,
            total-volume: new-volume,
            total-fees-paid: new-total-fees,
            avg-fee-percentage: new-avg-percentage,
            last-transaction: burn-block-height,
            discount-eligible: discount-eligible,
            optimization-score: optimization-score
        })
    )
)

;; Calculate optimization score (0-100)
(define-private (calculate-optimization-score (tx-count uint) (volume uint) (avg-fee-bp uint))
    (let (
        (volume-score (if (>= volume VOLUME-DISCOUNT-THRESHOLD) u40 (/ (* volume u40) VOLUME-DISCOUNT-THRESHOLD)))
        (frequency-score (if (>= tx-count FREQUENT-USER-THRESHOLD) u30 (/ (* tx-count u30) FREQUENT-USER-THRESHOLD)))
        (fee-efficiency-score (if (<= avg-fee-bp OPTIMAL-FEE-TARGET) u30 (- u30 (/ (- avg-fee-bp OPTIMAL-FEE-TARGET) u10))))
    )
        (+ volume-score (+ frequency-score fee-efficiency-score))
    )
)

;; Update time-based statistics
(define-private (update-time-based-stats (period-bucket uint) (volume uint) (fee uint))
    (let (
        (current-stats (default-to 
            { period-start: (* period-bucket MONTHLY-BLOCKS), period-end: (* (+ period-bucket u1) MONTHLY-BLOCKS),
              transaction-count: u0, total-volume: u0, total-fees: u0, avg-fee-percentage: u0, unique-users: u0 }
            (map-get? time-based-stats period-bucket)
        ))
        (new-count (+ (get transaction-count current-stats) u1))
        (new-volume (+ (get total-volume current-stats) volume))
        (new-total-fees (+ (get total-fees current-stats) fee))
        (new-avg-percentage (if (> new-volume u0) (/ (* new-total-fees u10000) new-volume) u0))
    )
        (map-set time-based-stats period-bucket {
            period-start: (get period-start current-stats),
            period-end: (get period-end current-stats),
            transaction-count: new-count,
            total-volume: new-volume,
            total-fees: new-total-fees,
            avg-fee-percentage: new-avg-percentage,
            unique-users: (get unique-users current-stats) ;; Would need more complex logic to track unique users
        })
    )
)

;; Public Functions

;; Record fee information from a transfer
(define-public (record-fee 
    (transfer-id uint)
    (sender principal)
    (recipient principal)
    (source-currency uint)
    (target-currency uint)
    (amount uint)
    (base-fee uint)
    (network-fee uint)
    (exchange-fee uint)
)
    (let (
        (record-id (+ (var-get fee-record-counter) u1))
        (total-fee (+ base-fee (+ network-fee exchange-fee)))
        (fee-percentage (calculate-fee-percentage total-fee amount))
        (period-bucket (get-period-bucket burn-block-height u3)) ;; Monthly bucket
    )
        ;; Validations
        (asserts! (not (var-get system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (> transfer-id u0) ERR-INVALID-TRANSFER-ID)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        
        ;; Create fee record
        (map-set fee-records record-id {
            transfer-id: transfer-id,
            sender: sender,
            recipient: recipient,
            source-currency: source-currency,
            target-currency: target-currency,
            amount: amount,
            base-fee: base-fee,
            network-fee: network-fee,
            exchange-fee: exchange-fee,
            total-fee: total-fee,
            fee-percentage: fee-percentage,
            recorded-at: burn-block-height
        })
        
        ;; Update statistics
        (update-corridor-stats source-currency target-currency amount total-fee)
        (update-user-stats sender amount total-fee)
        (update-time-based-stats period-bucket amount total-fee)
        
        ;; Update global counters
        (var-set fee-record-counter record-id)
        (var-set total-fees-tracked (+ (var-get total-fees-tracked) total-fee))
        (var-set total-transactions-tracked (+ (var-get total-transactions-tracked) u1))
        
        ;; Check for optimization opportunities
        (if (> fee-percentage HIGH-FEE-THRESHOLD)
            (begin
                (try! (create-optimization-recommendation sender "high-fee" total-fee "Consider using volume discounts or alternative corridors"))
                true
            )
            true
        )
        
        (ok record-id)
    )
)

;; Create optimization recommendation
(define-public (create-optimization-recommendation 
    (user principal)
    (rec-type (string-ascii 50))
    (potential-savings uint)
    (recommendation-text (string-ascii 200))
)
    (let (
        (recommendation-id (+ (var-get optimization-recommendations-count) u1))
    )
        (asserts! (not (var-get system-paused)) ERR-SYSTEM-PAUSED)
        
        (map-set optimization-recommendations recommendation-id {
            user: user,
            recommendation-type: rec-type,
            potential-savings: potential-savings,
            recommendation-text: recommendation-text,
            created-at: burn-block-height,
            is-active: true
        })
        
        (var-set optimization-recommendations-count recommendation-id)
        
        (ok recommendation-id)
    )
)

;; Update currency benchmark
(define-public (update-currency-benchmark 
    (currency uint)
    (benchmark-fee-bp uint)
    (market-avg-fee-bp uint)
    (competitive-fee-bp uint)
)
    (begin
        (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
        
        (map-set currency-benchmarks currency {
            currency-code: currency,
            benchmark-fee-bp: benchmark-fee-bp,
            market-avg-fee-bp: market-avg-fee-bp,
            competitive-fee-bp: competitive-fee-bp,
            last-updated: burn-block-height
        })
        
        (ok true)
    )
)

;; Generate fee report for user
(define-public (generate-user-fee-report (user principal) (period-blocks uint))
    (let (
        (user-stats (get-user-fee-stats user))
        (current-block burn-block-height)
        (period-start (- current-block period-blocks))
        (default-stats { total-transactions: u0, total-volume: u0, total-fees-paid: u0, 
                        avg-fee-percentage: u0, last-transaction: u0, discount-eligible: false, optimization-score: u0 })
        (stats (default-to default-stats user-stats))
    )
        ;; Return comprehensive fee analysis
        (ok {
            user: user,
            analysis-period: period-blocks,
            total-transactions: (get total-transactions stats),
            total-volume: (get total-volume stats),
            total-fees: (get total-fees-paid stats),
            avg-fee-percentage: (get avg-fee-percentage stats),
            optimization-score: (get optimization-score stats),
            discount-eligible: (get discount-eligible stats)
        })
    )
)

;; Mark optimization recommendation as used
(define-public (mark-recommendation-used (recommendation-id uint))
    (let (
        (recommendation (unwrap! (map-get? optimization-recommendations recommendation-id) ERR-INVALID-TRANSFER-ID))
    )
        (asserts! (not (var-get system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (is-eq tx-sender (get user recommendation)) ERR-UNAUTHORIZED)
        
        (map-set optimization-recommendations recommendation-id
            (merge recommendation { is-active: false })
        )
        
        (ok true)
    )
)

;; Pause/unpause system (admin only)
(define-public (set-system-pause (paused bool))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
        (var-set system-paused paused)
        (ok true)
    )
)

;; Transfer admin role
(define-public (transfer-admin (new-admin principal))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
        (var-set contract-admin new-admin)
        (ok true)
    )
)
