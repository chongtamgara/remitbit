;; title: remittance-core
;; version: 1.0.0
;; summary: Core remittance processing contract for cross-border payments
;; description: Handles peer-to-peer international transfers with exchange rate conversion,
;;              fee calculation, and transaction proof generation

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-INVALID-AMOUNT (err u101))
(define-constant ERR-INVALID-CURRENCY (err u102))
(define-constant ERR-INVALID-RATE (err u103))
(define-constant ERR-INSUFFICIENT-FUNDS (err u104))
(define-constant ERR-TRANSFER-NOT-FOUND (err u105))
(define-constant ERR-TRANSFER-COMPLETED (err u106))
(define-constant ERR-TRANSFER-CANCELLED (err u107))
(define-constant ERR-INVALID-RECIPIENT (err u108))
(define-constant ERR-SYSTEM-PAUSED (err u109))

;; Fee constants (basis points - 1/100 of 1%)
(define-constant BASE-FEE-BP u250) ;; 2.5%
(define-constant NETWORK-FEE-BP u50) ;; 0.5%
(define-constant EXCHANGE-FEE-BP u100) ;; 1.0%
(define-constant MIN-TRANSFER-AMOUNT u1000000) ;; 1 STX minimum
(define-constant MAX-TRANSFER-AMOUNT u1000000000000) ;; 1M STX maximum

;; Currency codes (as uint for efficiency)
(define-constant USD u1)
(define-constant EUR u2)
(define-constant GBP u3)
(define-constant JPY u4)
(define-constant CNY u5)
(define-constant STX u99)

;; Data Variables
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var system-paused bool false)
(define-data-var transfer-counter uint u0)
(define-data-var total-volume uint u0)
(define-data-var total-fees-collected uint u0)

;; Data Maps
;; Exchange rates (scaled by 1000000 for precision)
(define-map exchange-rates uint {
    rate: uint,
    last-updated: uint,
    is-active: bool
})

;; Transfer records
(define-map transfers uint {
    sender: principal,
    recipient: principal,
    amount: uint,
    source-currency: uint,
    target-currency: uint,
    exchange-rate: uint,
    converted-amount: uint,
    base-fee: uint,
    network-fee: uint,
    exchange-fee: uint,
    total-fee: uint,
    status: (string-ascii 20),
    created-at: uint,
    completed-at: uint,
    proof-hash: (buff 32)
})

;; User balances for different currencies
(define-map user-balances { user: principal, currency: uint } uint)

;; Transfer proofs for verification
(define-map transfer-proofs uint {
    transfer-id: uint,
    proof-data: (buff 256),
    verification-hash: (buff 32),
    created-at: uint
})

;; Currency information
(define-map currency-info uint {
    symbol: (string-ascii 3),
    name: (string-ascii 20),
    is-active: bool,
    min-amount: uint,
    max-amount: uint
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

;; Get transfer counter
(define-read-only (get-transfer-counter)
    (var-get transfer-counter)
)

;; Get total volume
(define-read-only (get-total-volume)
    (var-get total-volume)
)

;; Get total fees collected
(define-read-only (get-total-fees-collected)
    (var-get total-fees-collected)
)

;; Get exchange rate for currency
(define-read-only (get-exchange-rate (currency uint))
    (map-get? exchange-rates currency)
)

;; Get transfer details
(define-read-only (get-transfer (transfer-id uint))
    (map-get? transfers transfer-id)
)

;; Get user balance for currency
(define-read-only (get-user-balance (user principal) (currency uint))
    (default-to u0 (map-get? user-balances { user: user, currency: currency }))
)

;; Get transfer proof
(define-read-only (get-transfer-proof (transfer-id uint))
    (map-get? transfer-proofs transfer-id)
)

;; Get currency information
(define-read-only (get-currency-info (currency uint))
    (map-get? currency-info currency)
)

;; Calculate fees for a transfer
(define-read-only (calculate-fees (amount uint) (source-currency uint) (target-currency uint))
    (let (
        (base-fee (/ (* amount BASE-FEE-BP) u10000))
        (network-fee (/ (* amount NETWORK-FEE-BP) u10000))
        (exchange-fee (if (is-eq source-currency target-currency) 
                         u0 
                         (/ (* amount EXCHANGE-FEE-BP) u10000)))
        (total-fee (+ base-fee (+ network-fee exchange-fee)))
    )
        {
            base-fee: base-fee,
            network-fee: network-fee,
            exchange-fee: exchange-fee,
            total-fee: total-fee
        }
    )
)

;; Calculate converted amount
(define-read-only (calculate-converted-amount (amount uint) (rate uint))
    (/ (* amount rate) u1000000)
)

;; Private Functions

;; Validate currency
(define-private (is-valid-currency (currency uint))
    (match (map-get? currency-info currency)
        currency-data (get is-active currency-data)
        false
    )
)

;; Validate transfer amount
(define-private (is-valid-amount (amount uint))
    (and (>= amount MIN-TRANSFER-AMOUNT) (<= amount MAX-TRANSFER-AMOUNT))
)

;; Generate transfer proof hash
(define-private (generate-proof-hash (transfer-id uint) (sender principal) (recipient principal) (amount uint))
    (keccak256 (concat 
        (concat (unwrap-panic (to-consensus-buff? transfer-id)) (unwrap-panic (to-consensus-buff? sender)))
        (concat (unwrap-panic (to-consensus-buff? recipient)) (unwrap-panic (to-consensus-buff? amount)))
    ))
)

;; Update user balance
(define-private (update-user-balance (user principal) (currency uint) (amount uint) (is-credit bool))
    (let (
        (current-balance (get-user-balance user currency))
        (new-balance (if is-credit 
                        (+ current-balance amount)
                        (- current-balance amount)))
    )
        (map-set user-balances { user: user, currency: currency } new-balance)
    )
)

;; Public Functions

;; Initialize currency
(define-public (initialize-currency (currency uint) (symbol (string-ascii 3)) (name (string-ascii 20)) (min-amount uint) (max-amount uint))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
        (map-set currency-info currency {
            symbol: symbol,
            name: name,
            is-active: true,
            min-amount: min-amount,
            max-amount: max-amount
        })
        (ok true)
    )
)

;; Update exchange rate
(define-public (update-exchange-rate (currency uint) (rate uint))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-UNAUTHORIZED)
        (asserts! (> rate u0) ERR-INVALID-RATE)
        (map-set exchange-rates currency {
            rate: rate,
            last-updated: burn-block-height,
            is-active: true
        })
        (ok true)
    )
)

;; Create remittance transfer
(define-public (create-transfer 
    (recipient principal) 
    (amount uint) 
    (source-currency uint) 
    (target-currency uint)
)
    (let (
        (transfer-id (+ (var-get transfer-counter) u1))
        (exchange-rate-data (unwrap! (map-get? exchange-rates target-currency) ERR-INVALID-CURRENCY))
        (rate (get rate exchange-rate-data))
        (converted-amount (calculate-converted-amount amount rate))
        (fees (calculate-fees amount source-currency target-currency))
        (total-required (+ amount (get total-fee fees)))
        (proof-hash (generate-proof-hash transfer-id tx-sender recipient amount))
    )
        ;; Validations
        (asserts! (not (var-get system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (is-valid-amount amount) ERR-INVALID-AMOUNT)
        (asserts! (is-valid-currency source-currency) ERR-INVALID-CURRENCY)
        (asserts! (is-valid-currency target-currency) ERR-INVALID-CURRENCY)
        (asserts! (not (is-eq recipient tx-sender)) ERR-INVALID-RECIPIENT)
        (asserts! (get is-active exchange-rate-data) ERR-INVALID-RATE)
        
        ;; For STX transfers, check actual balance
        (if (is-eq source-currency STX)
            (asserts! (>= (stx-get-balance tx-sender) total-required) ERR-INSUFFICIENT-FUNDS)
            (asserts! (>= (get-user-balance tx-sender source-currency) total-required) ERR-INSUFFICIENT-FUNDS)
        )
        
        ;; Create transfer record
        (map-set transfers transfer-id {
            sender: tx-sender,
            recipient: recipient,
            amount: amount,
            source-currency: source-currency,
            target-currency: target-currency,
            exchange-rate: rate,
            converted-amount: converted-amount,
            base-fee: (get base-fee fees),
            network-fee: (get network-fee fees),
            exchange-fee: (get exchange-fee fees),
            total-fee: (get total-fee fees),
            status: "pending",
            created-at: burn-block-height,
            completed-at: u0,
            proof-hash: proof-hash
        })
        
        ;; Create transfer proof
        (map-set transfer-proofs transfer-id {
            transfer-id: transfer-id,
            proof-data: (concat proof-hash proof-hash), ;; Extended proof data
            verification-hash: proof-hash,
            created-at: burn-block-height
        })
        
        ;; Update counters
        (var-set transfer-counter transfer-id)
        
        (ok { transfer-id: transfer-id, proof-hash: proof-hash, converted-amount: converted-amount, total-fee: (get total-fee fees) })
    )
)

;; Execute transfer
(define-public (execute-transfer (transfer-id uint))
    (let (
        (transfer-data (unwrap! (map-get? transfers transfer-id) ERR-TRANSFER-NOT-FOUND))
        (sender (get sender transfer-data))
        (recipient (get recipient transfer-data))
        (amount (get amount transfer-data))
        (source-currency (get source-currency transfer-data))
        (target-currency (get target-currency transfer-data))
        (converted-amount (get converted-amount transfer-data))
        (total-fee (get total-fee transfer-data))
        (total-required (+ amount total-fee))
    )
        ;; Validations
        (asserts! (not (var-get system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (is-eq (get status transfer-data) "pending") ERR-TRANSFER-COMPLETED)
        (asserts! (or (is-eq tx-sender sender) (is-eq tx-sender (var-get contract-admin))) ERR-UNAUTHORIZED)
        
        ;; Process payment
        (if (is-eq source-currency STX)
            (try! (stx-transfer? total-required sender (as-contract tx-sender)))
            (update-user-balance sender source-currency total-required false)
        )
        
        ;; Credit recipient
        (if (is-eq target-currency STX)
            (try! (as-contract (stx-transfer? converted-amount tx-sender recipient)))
            (update-user-balance recipient target-currency converted-amount true)
        )
        
        ;; Update transfer status
        (map-set transfers transfer-id 
            (merge transfer-data { status: "completed", completed-at: burn-block-height })
        )
        
        ;; Update statistics
        (var-set total-volume (+ (var-get total-volume) amount))
        (var-set total-fees-collected (+ (var-get total-fees-collected) total-fee))
        
        (ok { transfer-id: transfer-id, status: "completed", converted-amount: converted-amount })
    )
)

;; Cancel transfer (by sender only)
(define-public (cancel-transfer (transfer-id uint))
    (let (
        (transfer-data (unwrap! (map-get? transfers transfer-id) ERR-TRANSFER-NOT-FOUND))
    )
        (asserts! (not (var-get system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (is-eq tx-sender (get sender transfer-data)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status transfer-data) "pending") ERR-TRANSFER-COMPLETED)
        
        ;; Update status
        (map-set transfers transfer-id 
            (merge transfer-data { status: "cancelled", completed-at: burn-block-height })
        )
        
        (ok true)
    )
)

;; Deposit funds for non-STX currencies
(define-public (deposit-funds (currency uint) (amount uint))
    (begin
        (asserts! (not (var-get system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (is-valid-currency currency) ERR-INVALID-CURRENCY)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (not (is-eq currency STX)) ERR-INVALID-CURRENCY) ;; STX handled natively
        
        ;; For demo purposes, we'll allow direct deposits
        ;; In production, this would integrate with actual currency systems
        (update-user-balance tx-sender currency amount true)
        
        (ok amount)
    )
)

;; Withdraw funds for non-STX currencies
(define-public (withdraw-funds (currency uint) (amount uint))
    (begin
        (asserts! (not (var-get system-paused)) ERR-SYSTEM-PAUSED)
        (asserts! (is-valid-currency currency) ERR-INVALID-CURRENCY)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (not (is-eq currency STX)) ERR-INVALID-CURRENCY)
        (asserts! (>= (get-user-balance tx-sender currency) amount) ERR-INSUFFICIENT-FUNDS)
        
        (update-user-balance tx-sender currency amount false)
        
        (ok amount)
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
