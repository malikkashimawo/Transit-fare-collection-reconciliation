;; Fare Reconciliation Manager Contract
;; Reconcile fare collections, track ridership data, manage farecard inventory, detect fraud, and generate revenue reports

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-insufficient-inventory (err u105))
(define-constant err-fraud-detected (err u106))

;; Payment types
(define-constant payment-cash u1)
(define-constant payment-card u2)
(define-constant payment-mobile u3)
(define-constant payment-farecard u4)

;; Farecard status
(define-constant card-active u1)
(define-constant card-used u2)
(define-constant card-expired u3)
(define-constant card-suspended u4)

;; Data Variables
(define-data-var total-routes uint u0)
(define-data-var total-revenue uint u0)
(define-data-var total-ridership uint u0)
(define-data-var total-farecards uint u0)
(define-data-var fraud-threshold uint u10)  ;; Max transactions per card per day

;; Data Maps
(define-map routes
    { route-id: uint }
    {
        route-name: (string-ascii 50),
        fare-price: uint,
        active: bool,
        total-revenue: uint,
        total-passengers: uint,
        last-reconciliation: uint
    }
)

(define-map fare-collections
    { collection-id: uint }
    {
        route-id: uint,
        collection-block: uint,
        payment-type: uint,
        amount: uint,
        passenger-count: uint,
        collector: principal,
        reconciled: bool
    }
)

(define-map farecards
    { card-id: uint }
    {
        fare-value: uint,
        status: uint,
        issue-block: uint,
        activation-block: uint,
        usage-count: uint,
        last-used: uint,
        holder: principal
    }
)

(define-map daily-reconciliation
    { route-id: uint, date: uint }
    {
        expected-revenue: uint,
        actual-revenue: uint,
        variance: int,
        passenger-count: uint,
        reconciled: bool,
        reconciler: principal
    }
)

(define-map ridership-stats
    { route-id: uint, period: uint }
    {
        total-passengers: uint,
        peak-passengers: uint,
        revenue-generated: uint,
        utilization-rate: uint
    }
)

(define-map fraud-alerts
    { alert-id: uint }
    {
        card-id: uint,
        detection-block: uint,
        alert-type: (string-ascii 50),
        resolved: bool,
        resolver: principal
    }
)

;; Route Management Functions

(define-public (register-route
    (route-id uint)
    (route-name (string-ascii 50))
    (fare-price uint)
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-none (map-get? routes { route-id: route-id })) err-already-exists)
        (asserts! (> fare-price u0) err-invalid-amount)
        
        (map-set routes
            { route-id: route-id }
            {
                route-name: route-name,
                fare-price: fare-price,
                active: true,
                total-revenue: u0,
                total-passengers: u0,
                last-reconciliation: u0
            }
        )
        (var-set total-routes (+ (var-get total-routes) u1))
        (ok true)
    )
)

;; Fare Collection Functions

(define-public (record-fare-collection
    (collection-id uint)
    (route-id uint)
    (payment-type uint)
    (amount uint)
    (passenger-count uint)
)
    (let
        (
            (route-data (unwrap! (map-get? routes { route-id: route-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (get active route-data)) err-unauthorized)
        (asserts! (is-none (map-get? fare-collections { collection-id: collection-id })) err-already-exists)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (and (>= payment-type payment-cash) (<= payment-type payment-farecard)) err-invalid-amount)
        
        (map-set fare-collections
            { collection-id: collection-id }
            {
                route-id: route-id,
                collection-block: block-height,
                payment-type: payment-type,
                amount: amount,
                passenger-count: passenger-count,
                collector: tx-sender,
                reconciled: false
            }
        )
        
        (map-set routes
            { route-id: route-id }
            (merge route-data {
                total-revenue: (+ (get total-revenue route-data) amount),
                total-passengers: (+ (get total-passengers route-data) passenger-count)
            })
        )
        
        (var-set total-revenue (+ (var-get total-revenue) amount))
        (var-set total-ridership (+ (var-get total-ridership) passenger-count))
        (ok true)
    )
)

;; Reconciliation Functions

(define-public (reconcile-daily-revenue
    (route-id uint)
    (date uint)
    (expected-revenue uint)
    (actual-revenue uint)
    (passenger-count uint)
)
    (let
        (
            (route-data (unwrap! (map-get? routes { route-id: route-id }) err-not-found))
            (variance (- (to-int actual-revenue) (to-int expected-revenue)))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set daily-reconciliation
            { route-id: route-id, date: date }
            {
                expected-revenue: expected-revenue,
                actual-revenue: actual-revenue,
                variance: variance,
                passenger-count: passenger-count,
                reconciled: true,
                reconciler: tx-sender
            }
        )
        
        (map-set routes
            { route-id: route-id }
            (merge route-data { last-reconciliation: block-height })
        )
        (ok true)
    )
)

;; Farecard Management Functions

(define-public (issue-farecard
    (card-id uint)
    (fare-value uint)
    (holder principal)
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-none (map-get? farecards { card-id: card-id })) err-already-exists)
        (asserts! (> fare-value u0) err-invalid-amount)
        
        (map-set farecards
            { card-id: card-id }
            {
                fare-value: fare-value,
                status: card-active,
                issue-block: block-height,
                activation-block: u0,
                usage-count: u0,
                last-used: u0,
                holder: holder
            }
        )
        (var-set total-farecards (+ (var-get total-farecards) u1))
        (ok true)
    )
)

(define-public (use-farecard (card-id uint) (route-id uint))
    (let
        (
            (card-data (unwrap! (map-get? farecards { card-id: card-id }) err-not-found))
            (route-data (unwrap! (map-get? routes { route-id: route-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get holder card-data)) err-unauthorized)
        (asserts! (is-eq (get status card-data) card-active) err-unauthorized)
        (asserts! (>= (get fare-value card-data) (get fare-price route-data)) err-insufficient-inventory)
        
        ;; Check for fraud (excessive usage)
        (if (> (get usage-count card-data) (var-get fraud-threshold))
            (begin
                (map-set fraud-alerts
                    { alert-id: card-id }
                    {
                        card-id: card-id,
                        detection-block: block-height,
                        alert-type: "excessive-usage",
                        resolved: false,
                        resolver: contract-owner
                    }
                )
                err-fraud-detected
            )
            (begin
                (map-set farecards
                    { card-id: card-id }
                    (merge card-data {
                        fare-value: (- (get fare-value card-data) (get fare-price route-data)),
                        usage-count: (+ (get usage-count card-data) u1),
                        last-used: block-height,
                        status: (if (is-eq (- (get fare-value card-data) (get fare-price route-data)) u0)
                            card-used
                            card-active
                        )
                    })
                )
                (ok true)
            )
        )
    )
)

(define-public (suspend-farecard (card-id uint))
    (let
        (
            (card-data (unwrap! (map-get? farecards { card-id: card-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (ok (map-set farecards
            { card-id: card-id }
            (merge card-data { status: card-suspended })
        ))
    )
)

;; Ridership Statistics Functions

(define-public (update-ridership-stats
    (route-id uint)
    (period uint)
    (total-passengers uint)
    (peak-passengers uint)
    (utilization-rate uint)
)
    (let
        (
            (route-data (unwrap! (map-get? routes { route-id: route-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (ok (map-set ridership-stats
            { route-id: route-id, period: period }
            {
                total-passengers: total-passengers,
                peak-passengers: peak-passengers,
                revenue-generated: (get total-revenue route-data),
                utilization-rate: utilization-rate
            }
        ))
    )
)

;; Fraud Management Functions

(define-public (resolve-fraud-alert (alert-id uint))
    (let
        (
            (alert-data (unwrap! (map-get? fraud-alerts { alert-id: alert-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (ok (map-set fraud-alerts
            { alert-id: alert-id }
            (merge alert-data {
                resolved: true,
                resolver: tx-sender
            })
        ))
    )
)

;; Read-Only Functions

(define-read-only (get-route (route-id uint))
    (map-get? routes { route-id: route-id })
)

(define-read-only (get-fare-collection (collection-id uint))
    (map-get? fare-collections { collection-id: collection-id })
)

(define-read-only (get-farecard (card-id uint))
    (map-get? farecards { card-id: card-id })
)

(define-read-only (get-daily-reconciliation (route-id uint) (date uint))
    (map-get? daily-reconciliation { route-id: route-id, date: date })
)

(define-read-only (get-ridership-stats (route-id uint) (period uint))
    (map-get? ridership-stats { route-id: route-id, period: period })
)

(define-read-only (get-fraud-alert (alert-id uint))
    (map-get? fraud-alerts { alert-id: alert-id })
)

(define-read-only (get-total-routes)
    (ok (var-get total-routes))
)

(define-read-only (get-total-revenue)
    (ok (var-get total-revenue))
)

(define-read-only (get-total-ridership)
    (ok (var-get total-ridership))
)

(define-read-only (get-total-farecards)
    (ok (var-get total-farecards))
)

