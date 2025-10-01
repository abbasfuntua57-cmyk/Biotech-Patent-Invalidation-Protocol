;; patent-landscape-oracle
;; Patent database monitoring, prior art detection, and litigation tracking for IP protection

;; Constants
(define-constant ERR_UNAUTHORIZED u401)
(define-constant ERR_PATENT_NOT_FOUND u404)
(define-constant ERR_INVALID_INPUT u400)
(define-constant ERR_ALREADY_EXISTS u409)
(define-constant ERR_INSUFFICIENT_FUNDS u402)

(define-constant MAX_PATENT_STRENGTH u100)
(define-constant MIN_PATENT_STRENGTH u1)
(define-constant ORACLE_FEE u1000000) ;; 1 STX in microSTX

;; Data Variables
(define-data-var contract-owner principal tx-sender)
(define-data-var oracle-active bool true)
(define-data-var total-patents-monitored uint u0)
(define-data-var last-update-block uint u0)

;; Data Maps
(define-map patents
    { patent-id: (string-ascii 50) }
    {
        owner: principal,
        jurisdiction: (string-ascii 20),
        filing-date: uint,
        strength-score: uint,
        threat-level: (string-ascii 20),
        active: bool,
        last-assessment: uint
    }
)

(define-map patent-threats
    { patent-id: (string-ascii 50), threat-id: (string-ascii 30) }
    {
        threat-type: (string-ascii 30),
        severity: uint,
        description: (string-ascii 200),
        detected-block: uint,
        status: (string-ascii 20)
    }
)

(define-map litigation-tracker
    { case-id: (string-ascii 40) }
    {
        patent-id: (string-ascii 50),
        plaintiff: (string-ascii 100),
        defendant: (string-ascii 100),
        case-type: (string-ascii 30),
        filing-date: uint,
        status: (string-ascii 20),
        risk-level: uint
    }
)

(define-map prior-art-database
    { art-id: (string-ascii 40) }
    {
        patent-id: (string-ascii 50),
        art-type: (string-ascii 30),
        publication-date: uint,
        relevance-score: uint,
        source: (string-ascii 100),
        impact-assessment: (string-ascii 20)
    }
)

(define-map authorized-oracles
    { oracle: principal }
    { active: bool, reputation: uint }
)

;; Private Functions
(define-private (is-contract-owner (caller principal))
    (is-eq caller (var-get contract-owner))
)

(define-private (is-authorized-oracle (caller principal))
    (match (map-get? authorized-oracles { oracle: caller })
        oracle-data (get active oracle-data)
        false
    )
)

(define-private (calculate-threat-impact (severity uint) (patent-strength uint))
    (if (> severity u50)
        (if (< patent-strength u30)
            "critical"
            (if (< patent-strength u60)
                "high"
                "medium"
            )
        )
        (if (< patent-strength u40)
            "medium"
            "low"
        )
    )
)

(define-private (update-patent-strength (patent-id (string-ascii 50)) (new-strength uint))
    (match (map-get? patents { patent-id: patent-id })
        patent-data
        (map-set patents
            { patent-id: patent-id }
            (merge patent-data {
                strength-score: new-strength,
                last-assessment: stacks-block-height
            })
        )
        false
    )
)

;; Public Functions
(define-public (register-patent (patent-id (string-ascii 50)) 
                               (jurisdiction (string-ascii 20))
                               (filing-date uint))
    (let ((caller tx-sender))
        (asserts! (> (len patent-id) u0) (err ERR_INVALID_INPUT))
        (asserts! (> (len jurisdiction) u0) (err ERR_INVALID_INPUT))
        (asserts! (is-none (map-get? patents { patent-id: patent-id })) (err ERR_ALREADY_EXISTS))
        
        (map-set patents
            { patent-id: patent-id }
            {
                owner: caller,
                jurisdiction: jurisdiction,
                filing-date: filing-date,
                strength-score: u50, ;; Initial neutral score
                threat-level: "low",
                active: true,
                last-assessment: stacks-block-height
            }
        )
        
        (var-set total-patents-monitored (+ (var-get total-patents-monitored) u1))
        (ok true)
    )
)

(define-public (update-patent-assessment (patent-id (string-ascii 50))
                                        (strength-score uint)
                                        (threat-level (string-ascii 20)))
    (let ((caller tx-sender))
        (asserts! (or (is-contract-owner caller) (is-authorized-oracle caller)) (err ERR_UNAUTHORIZED))
        (asserts! (and (>= strength-score MIN_PATENT_STRENGTH) 
                      (<= strength-score MAX_PATENT_STRENGTH)) (err ERR_INVALID_INPUT))
        
        (match (map-get? patents { patent-id: patent-id })
            patent-data
            (begin
                (map-set patents
                    { patent-id: patent-id }
                    (merge patent-data {
                        strength-score: strength-score,
                        threat-level: threat-level,
                        last-assessment: stacks-block-height
                    })
                )
                (ok true)
            )
            (err ERR_PATENT_NOT_FOUND)
        )
    )
)

(define-public (report-threat (patent-id (string-ascii 50))
                             (threat-id (string-ascii 30))
                             (threat-type (string-ascii 30))
                             (severity uint)
                             (description (string-ascii 200)))
    (let ((caller tx-sender))
        (asserts! (or (is-contract-owner caller) (is-authorized-oracle caller)) (err ERR_UNAUTHORIZED))
        (asserts! (is-some (map-get? patents { patent-id: patent-id })) (err ERR_PATENT_NOT_FOUND))
        (asserts! (<= severity u100) (err ERR_INVALID_INPUT))
        
        (map-set patent-threats
            { patent-id: patent-id, threat-id: threat-id }
            {
                threat-type: threat-type,
                severity: severity,
                description: description,
                detected-block: stacks-block-height,
                status: "active"
            }
        )
        
        ;; Update patent threat level based on severity
        (let ((patent-data (unwrap! (map-get? patents { patent-id: patent-id }) (err ERR_PATENT_NOT_FOUND))))
            (let ((impact-level (calculate-threat-impact severity (get strength-score patent-data))))
                (try! (update-patent-assessment patent-id (get strength-score patent-data) impact-level))
            )
        )
        
        (ok true)
    )
)

(define-public (track-litigation (case-id (string-ascii 40))
                                (patent-id (string-ascii 50))
                                (plaintiff (string-ascii 100))
                                (defendant (string-ascii 100))
                                (case-type (string-ascii 30))
                                (risk-level uint))
    (let ((caller tx-sender))
        (asserts! (or (is-contract-owner caller) (is-authorized-oracle caller)) (err ERR_UNAUTHORIZED))
        (asserts! (is-some (map-get? patents { patent-id: patent-id })) (err ERR_PATENT_NOT_FOUND))
        (asserts! (<= risk-level u100) (err ERR_INVALID_INPUT))
        
        (map-set litigation-tracker
            { case-id: case-id }
            {
                patent-id: patent-id,
                plaintiff: plaintiff,
                defendant: defendant,
                case-type: case-type,
                filing-date: stacks-block-height,
                status: "pending",
                risk-level: risk-level
            }
        )
        
        (ok true)
    )
)

(define-public (record-prior-art (art-id (string-ascii 40))
                                (patent-id (string-ascii 50))
                                (art-type (string-ascii 30))
                                (publication-date uint)
                                (relevance-score uint)
                                (source (string-ascii 100)))
    (let ((caller tx-sender))
        (asserts! (or (is-contract-owner caller) (is-authorized-oracle caller)) (err ERR_UNAUTHORIZED))
        (asserts! (is-some (map-get? patents { patent-id: patent-id })) (err ERR_PATENT_NOT_FOUND))
        (asserts! (<= relevance-score u100) (err ERR_INVALID_INPUT))
        
        (let ((impact-level (if (> relevance-score u80) "high" (if (> relevance-score u50) "medium" "low"))))
            (map-set prior-art-database
                { art-id: art-id }
                {
                    patent-id: patent-id,
                    art-type: art-type,
                    publication-date: publication-date,
                    relevance-score: relevance-score,
                    source: source,
                    impact-assessment: impact-level
                }
            )
        )
        
        (ok true)
    )
)

(define-public (authorize-oracle (oracle principal) (reputation uint))
    (let ((caller tx-sender))
        (asserts! (is-contract-owner caller) (err ERR_UNAUTHORIZED))
        (map-set authorized-oracles
            { oracle: oracle }
            { active: true, reputation: reputation }
        )
        (ok true)
    )
)

(define-public (deactivate-oracle (oracle principal))
    (let ((caller tx-sender))
        (asserts! (is-contract-owner caller) (err ERR_UNAUTHORIZED))
        (map-set authorized-oracles
            { oracle: oracle }
            { active: false, reputation: u0 }
        )
        (ok true)
    )
)

(define-public (update-oracle-status (status bool))
    (let ((caller tx-sender))
        (asserts! (is-contract-owner caller) (err ERR_UNAUTHORIZED))
        (var-set oracle-active status)
        (var-set last-update-block stacks-block-height)
        (ok true)
    )
)

;; Read-only Functions
(define-read-only (get-patent-info (patent-id (string-ascii 50)))
    (map-get? patents { patent-id: patent-id })
)

(define-read-only (get-threat-info (patent-id (string-ascii 50)) (threat-id (string-ascii 30)))
    (map-get? patent-threats { patent-id: patent-id, threat-id: threat-id })
)

(define-read-only (get-litigation-info (case-id (string-ascii 40)))
    (map-get? litigation-tracker { case-id: case-id })
)

(define-read-only (get-prior-art-info (art-id (string-ascii 40)))
    (map-get? prior-art-database { art-id: art-id })
)

(define-read-only (get-oracle-status)
    {
        active: (var-get oracle-active),
        total-patents: (var-get total-patents-monitored),
        last-update: (var-get last-update-block),
        owner: (var-get contract-owner)
    }
)

(define-read-only (is-oracle-authorized (oracle principal))
    (match (map-get? authorized-oracles { oracle: oracle })
        oracle-data (get active oracle-data)
        false
    )
)

