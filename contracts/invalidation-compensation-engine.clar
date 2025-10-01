;; invalidation-compensation-engine
;; Automated payouts for successful patent challenges and forced licensing requirements

;; Constants
(define-constant ERR_UNAUTHORIZED u401)
(define-constant ERR_POLICY_NOT_FOUND u404)
(define-constant ERR_INVALID_INPUT u400)
(define-constant ERR_ALREADY_EXISTS u409)
(define-constant ERR_INSUFFICIENT_FUNDS u402)
(define-constant ERR_CLAIM_EXPIRED u408)
(define-constant ERR_CLAIM_ALREADY_PROCESSED u410)

(define-constant MAX_COVERAGE_AMOUNT u100000000000000) ;; 100M STX in microSTX
(define-constant MIN_COVERAGE_AMOUNT u1000000) ;; 1 STX in microSTX
(define-constant PROCESSING_FEE u100000) ;; 0.1 STX in microSTX
(define-constant CLAIM_WINDOW u144) ;; 1 day in blocks (~10 min blocks)

;; Data Variables
(define-data-var contract-owner principal tx-sender)
(define-data-var engine-active bool true)
(define-data-var total-policies uint u0)
(define-data-var total-claims-paid uint u0)
(define-data-var total-amount-paid uint u0)
(define-data-var reserve-pool uint u0)

;; Data Maps
(define-map insurance-policies
    { policy-id: (string-ascii 40) }
    {
        insured: principal,
        patent-id: (string-ascii 50),
        coverage-amount: uint,
        premium-paid: uint,
        policy-start: uint,
        policy-end: uint,
        active: bool,
        claim-count: uint
    }
)

(define-map invalidation-events
    { event-id: (string-ascii 40) }
    {
        patent-id: (string-ascii 50),
        event-type: (string-ascii 30),
        invalidation-date: uint,
        authority: (string-ascii 100),
        reason: (string-ascii 200),
        verified: bool,
        compensation-due: uint
    }
)

(define-map compensation-claims
    { claim-id: (string-ascii 40) }
    {
        policy-id: (string-ascii 40),
        event-id: (string-ascii 40),
        claimant: principal,
        claim-amount: uint,
        filed-date: uint,
        processed-date: uint,
        status: (string-ascii 20),
        payout-amount: uint
    }
)

(define-map forced-licensing
    { license-id: (string-ascii 40) }
    {
        patent-id: (string-ascii 50),
        licensee: principal,
        licensor: principal,
        royalty-rate: uint,
        effective-date: uint,
        compensation-amount: uint,
        status: (string-ascii 20)
    }
)

(define-map coverage-terms
    { term-id: (string-ascii 30) }
    {
        coverage-type: (string-ascii 30),
        base-rate: uint,
        risk-multiplier: uint,
        max-payout: uint,
        waiting-period: uint
    }
)

(define-map authorized-validators
    { validator: principal }
    { active: bool, reputation: uint }
)

;; Private Functions
(define-private (is-contract-owner (caller principal))
    (is-eq caller (var-get contract-owner))
)

(define-private (is-authorized-validator (caller principal))
    (match (map-get? authorized-validators { validator: caller })
        validator-data (get active validator-data)
        false
    )
)

(define-private (calculate-compensation (coverage-amount uint) (event-type (string-ascii 30)) (severity uint))
    (let (
        (base-payout (/ (* coverage-amount severity) u100))
        (adjustment-factor (if (is-eq event-type "court-invalidation")
                              u100  ;; Full coverage for court decisions
                              (if (is-eq event-type "office-invalidation")
                                  u90   ;; 90% for patent office decisions
                                  (if (is-eq event-type "prior-art-challenge")
                                      u75   ;; 75% for prior art challenges
                                      u50   ;; 50% for regulatory changes
                                  )
                              )
                           ))
    )
        (/ (* base-payout adjustment-factor) u100)
    )
)

(define-private (validate-claim-eligibility (policy-id (string-ascii 40)) (event-id (string-ascii 40)))
    (match (map-get? insurance-policies { policy-id: policy-id })
        policy-data
        (match (map-get? invalidation-events { event-id: event-id })
            event-data
            (and
                (get active policy-data)
                (get verified event-data)
                (>= (get invalidation-date event-data) (get policy-start policy-data))
                (<= (get invalidation-date event-data) (get policy-end policy-data))
                (is-eq (get patent-id policy-data) (get patent-id event-data))
            )
            false
        )
        false
    )
)

(define-private (process-automatic-payout (policy-id (string-ascii 40)) (claim-amount uint))
    (let ((policy-data (unwrap! (map-get? insurance-policies { policy-id: policy-id }) (err ERR_POLICY_NOT_FOUND))))
        (if (>= (var-get reserve-pool) claim-amount)
            (begin
                (var-set reserve-pool (- (var-get reserve-pool) claim-amount))
                (var-set total-claims-paid (+ (var-get total-claims-paid) u1))
                (var-set total-amount-paid (+ (var-get total-amount-paid) claim-amount))
                (try! (stx-transfer? claim-amount (as-contract tx-sender) (get insured policy-data)))
                (ok true)
            )
            (err ERR_INSUFFICIENT_FUNDS)
        )
    )
)

;; Public Functions
(define-public (create-policy (policy-id (string-ascii 40))
                             (patent-id (string-ascii 50))
                             (coverage-amount uint)
                             (policy-duration uint))
    (let ((caller tx-sender))
        (asserts! (> (len policy-id) u0) (err ERR_INVALID_INPUT))
        (asserts! (> (len patent-id) u0) (err ERR_INVALID_INPUT))
        (asserts! (and (>= coverage-amount MIN_COVERAGE_AMOUNT) 
                      (<= coverage-amount MAX_COVERAGE_AMOUNT)) (err ERR_INVALID_INPUT))
        (asserts! (is-none (map-get? insurance-policies { policy-id: policy-id })) (err ERR_ALREADY_EXISTS))
        
        (let (
            (premium-amount (/ coverage-amount u100)) ;; 1% of coverage as premium
            (policy-end (+ stacks-block-height policy-duration))
        )
            ;; Collect premium
            (try! (stx-transfer? premium-amount caller (as-contract tx-sender)))
            
            ;; Add premium to reserve pool
            (var-set reserve-pool (+ (var-get reserve-pool) premium-amount))
            
            ;; Create policy
            (map-set insurance-policies
                { policy-id: policy-id }
                {
                    insured: caller,
                    patent-id: patent-id,
                    coverage-amount: coverage-amount,
                    premium-paid: premium-amount,
                    policy-start: stacks-block-height,
                    policy-end: policy-end,
                    active: true,
                    claim-count: u0
                }
            )
            
            (var-set total-policies (+ (var-get total-policies) u1))
            (ok true)
        )
    )
)

(define-public (report-invalidation-event (event-id (string-ascii 40))
                                         (patent-id (string-ascii 50))
                                         (event-type (string-ascii 30))
                                         (authority (string-ascii 100))
                                         (reason (string-ascii 200))
                                         (compensation-due uint))
    (let ((caller tx-sender))
        (asserts! (or (is-contract-owner caller) (is-authorized-validator caller)) (err ERR_UNAUTHORIZED))
        (asserts! (> (len event-id) u0) (err ERR_INVALID_INPUT))
        (asserts! (> (len patent-id) u0) (err ERR_INVALID_INPUT))
        
        (map-set invalidation-events
            { event-id: event-id }
            {
                patent-id: patent-id,
                event-type: event-type,
                invalidation-date: stacks-block-height,
                authority: authority,
                reason: reason,
                verified: true,
                compensation-due: compensation-due
            }
        )
        
        (ok true)
    )
)

(define-public (file-compensation-claim (claim-id (string-ascii 40))
                                       (policy-id (string-ascii 40))
                                       (event-id (string-ascii 40))
                                       (claim-amount uint))
    (let ((caller tx-sender))
        (asserts! (> (len claim-id) u0) (err ERR_INVALID_INPUT))
        (asserts! (validate-claim-eligibility policy-id event-id) (err ERR_INVALID_INPUT))
        
        (let (
            (policy-data (unwrap! (map-get? insurance-policies { policy-id: policy-id }) (err ERR_POLICY_NOT_FOUND)))
            (event-data (unwrap! (map-get? invalidation-events { event-id: event-id }) (err ERR_POLICY_NOT_FOUND)))
        )
            (asserts! (is-eq caller (get insured policy-data)) (err ERR_UNAUTHORIZED))
            (asserts! (<= claim-amount (get coverage-amount policy-data)) (err ERR_INVALID_INPUT))
            
            ;; Calculate actual compensation based on event type
            (let ((calculated-compensation (calculate-compensation 
                                          (get coverage-amount policy-data)
                                          (get event-type event-data)
                                          u100)))
                (let ((final-amount (if (<= claim-amount calculated-compensation)
                                       claim-amount
                                       calculated-compensation)))
                    
                    ;; Create claim record
                    (map-set compensation-claims
                        { claim-id: claim-id }
                        {
                            policy-id: policy-id,
                            event-id: event-id,
                            claimant: caller,
                            claim-amount: final-amount,
                            filed-date: stacks-block-height,
                            processed-date: u0,
                            status: "filed",
                            payout-amount: u0
                        }
                    )
                    
                    ;; Process automatic payout if conditions are met
                    (if (and (get verified event-data) 
                             (> (var-get reserve-pool) final-amount))
                        (process-claim claim-id)
                        (ok true)
                    )
                )
            )
        )
    )
)

(define-public (process-claim (claim-id (string-ascii 40)))
    (let ((caller tx-sender))
        (match (map-get? compensation-claims { claim-id: claim-id })
            claim-data
            (begin
                (asserts! (or (is-contract-owner caller) 
                             (is-authorized-validator caller)
                             (is-eq caller (get claimant claim-data))) (err ERR_UNAUTHORIZED))
                (asserts! (is-eq (get status claim-data) "filed") (err ERR_CLAIM_ALREADY_PROCESSED))
                
                (let ((payout-amount (get claim-amount claim-data)))
                    ;; Process payout
                    (try! (process-automatic-payout (get policy-id claim-data) payout-amount))
                    
                    ;; Update claim status
                    (map-set compensation-claims
                        { claim-id: claim-id }
                        (merge claim-data {
                            processed-date: stacks-block-height,
                            status: "paid",
                            payout-amount: payout-amount
                        })
                    )
                    
                    ;; Update policy claim count
                    (let ((policy-data (unwrap! (map-get? insurance-policies { policy-id: (get policy-id claim-data) }) (err ERR_POLICY_NOT_FOUND))))
                        (map-set insurance-policies
                            { policy-id: (get policy-id claim-data) }
                            (merge policy-data {
                                claim-count: (+ (get claim-count policy-data) u1)
                            })
                        )
                    )
                    
                    (ok true)
                )
            )
            (err ERR_POLICY_NOT_FOUND)
        )
    )
)

(define-public (handle-forced-licensing (license-id (string-ascii 40))
                                       (patent-id (string-ascii 50))
                                       (licensee principal)
                                       (licensor principal)
                                       (royalty-rate uint)
                                       (compensation-amount uint))
    (let ((caller tx-sender))
        (asserts! (or (is-contract-owner caller) (is-authorized-validator caller)) (err ERR_UNAUTHORIZED))
        (asserts! (> (len license-id) u0) (err ERR_INVALID_INPUT))
        (asserts! (<= royalty-rate u10000) (err ERR_INVALID_INPUT)) ;; Max 100% royalty
        
        (map-set forced-licensing
            { license-id: license-id }
            {
                patent-id: patent-id,
                licensee: licensee,
                licensor: licensor,
                royalty-rate: royalty-rate,
                effective-date: stacks-block-height,
                compensation-amount: compensation-amount,
                status: "active"
            }
        )
        
        ;; Transfer compensation to original patent holder
        (if (> compensation-amount u0)
            (begin
                (try! (stx-transfer? compensation-amount (as-contract tx-sender) licensor))
                (ok true)
            )
            (ok true)
        )
    )
)

(define-public (fund-reserve-pool (amount uint))
    (let ((caller tx-sender))
        (try! (stx-transfer? amount caller (as-contract tx-sender)))
        (var-set reserve-pool (+ (var-get reserve-pool) amount))
        (ok true)
    )
)

(define-public (authorize-validator (validator principal) (reputation uint))
    (let ((caller tx-sender))
        (asserts! (is-contract-owner caller) (err ERR_UNAUTHORIZED))
        (map-set authorized-validators
            { validator: validator }
            { active: true, reputation: reputation }
        )
        (ok true)
    )
)

(define-public (deactivate-validator (validator principal))
    (let ((caller tx-sender))
        (asserts! (is-contract-owner caller) (err ERR_UNAUTHORIZED))
        (map-set authorized-validators
            { validator: validator }
            { active: false, reputation: u0 }
        )
        (ok true)
    )
)

(define-public (update-engine-status (status bool))
    (let ((caller tx-sender))
        (asserts! (is-contract-owner caller) (err ERR_UNAUTHORIZED))
        (var-set engine-active status)
        (ok true)
    )
)

;; Read-only Functions
(define-read-only (get-policy-info (policy-id (string-ascii 40)))
    (map-get? insurance-policies { policy-id: policy-id })
)

(define-read-only (get-invalidation-event (event-id (string-ascii 40)))
    (map-get? invalidation-events { event-id: event-id })
)

(define-read-only (get-claim-info (claim-id (string-ascii 40)))
    (map-get? compensation-claims { claim-id: claim-id })
)

(define-read-only (get-license-info (license-id (string-ascii 40)))
    (map-get? forced-licensing { license-id: license-id })
)

(define-read-only (get-engine-status)
    {
        active: (var-get engine-active),
        total-policies: (var-get total-policies),
        total-claims-paid: (var-get total-claims-paid),
        total-amount-paid: (var-get total-amount-paid),
        reserve-pool: (var-get reserve-pool),
        owner: (var-get contract-owner)
    }
)

(define-read-only (is-validator-authorized (validator principal))
    (match (map-get? authorized-validators { validator: validator })
        validator-data (get active validator-data)
        false
    )
)

(define-read-only (get-reserve-balance)
    (var-get reserve-pool)
)

