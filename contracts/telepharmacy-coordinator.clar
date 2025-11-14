
;; title: telepharmacy-coordinator
;; version: 1.0.0
;; summary: Coordinate remote verification, manage automated dispensing, conduct video consultations, ensure compliance, and expand rural access
;; description: Rural healthcare platform enabling remote pharmacist verification, coordinating automated dispensing, and expanding access

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-site-not-found (err u102))
(define-constant err-prescription-not-found (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-already-verified (err u105))
(define-constant err-pharmacist-not-authorized (err u106))
(define-constant err-consultation-not-found (err u107))
(define-constant err-invalid-license (err u108))

;; Prescription status constants
(define-constant status-submitted u1)
(define-constant status-under-review u2)
(define-constant status-verified u3)
(define-constant status-dispensed u4)
(define-constant status-rejected u5)

;; Consultation status constants
(define-constant consultation-scheduled u1)
(define-constant consultation-completed u2)
(define-constant consultation-cancelled u3)

;; data vars
(define-data-var site-nonce uint u0)
(define-data-var prescription-nonce uint u0)
(define-data-var consultation-nonce uint u0)
(define-data-var dispensing-nonce uint u0)
(define-data-var compliance-nonce uint u0)

;; data maps
(define-map telepharmacy-sites
  uint
  {
    facility-name: (string-ascii 100),
    location: (string-ascii 100),
    administrator: principal,
    supervising-pharmacist: principal,
    machine-id: (string-ascii 50),
    active: bool,
    registered-at: uint
  }
)

(define-map prescriptions
  uint
  {
    site-id: uint,
    patient-id: (string-ascii 50),
    prescriber: (string-ascii 100),
    medication: (string-ascii 100),
    dosage: (string-ascii 50),
    quantity: uint,
    status: uint,
    submitted-at: uint,
    verified-by: (optional principal),
    verified-at: (optional uint),
    is-controlled: bool
  }
)

(define-map consultations
  uint
  {
    site-id: uint,
    patient-id: (string-ascii 50),
    pharmacist: principal,
    consultation-type: (string-ascii 50),
    scheduled-time: uint,
    duration: uint,
    status: uint,
    notes: (string-ascii 200),
    completed-at: (optional uint)
  }
)

(define-map dispensing-records
  uint
  {
    prescription-id: uint,
    site-id: uint,
    authorized-by: principal,
    dispensed-at: uint,
    machine-id: (string-ascii 50),
    barcode-verified: bool,
    patient-counseled: bool
  }
)

(define-map compliance-logs
  uint
  {
    site-id: uint,
    record-type: (string-ascii 50),
    pharmacist: principal,
    timestamp: uint,
    description: (string-ascii 200),
    controlled-substance: bool
  }
)

(define-map authorized-pharmacists
  principal
  {
    license-number: (string-ascii 50),
    state: (string-ascii 20),
    authorized: bool,
    authorization-date: uint
  }
)

(define-map site-administrators uint principal)

;; Pharmacist authorization functions
(define-public (authorize-pharmacist 
    (pharmacist principal) 
    (license-number (string-ascii 50))
    (state (string-ascii 20)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-pharmacists pharmacist {
      license-number: license-number,
      state: state,
      authorized: true,
      authorization-date: block-height
    }))
  )
)

(define-public (revoke-pharmacist (pharmacist principal))
  (let
    (
      (pharmacist-data (unwrap! (map-get? authorized-pharmacists pharmacist) err-pharmacist-not-authorized))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-pharmacists pharmacist
      (merge pharmacist-data { authorized: false })
    ))
  )
)

;; Site management functions
(define-public (register-telepharmacy-site
    (facility-name (string-ascii 100))
    (location (string-ascii 100))
    (supervising-pharmacist principal)
    (machine-id (string-ascii 50)))
  (let
    (
      (site-id (+ (var-get site-nonce) u1))
      (pharmacist-data (unwrap! (map-get? authorized-pharmacists supervising-pharmacist) err-pharmacist-not-authorized))
    )
    (asserts! (get authorized pharmacist-data) err-pharmacist-not-authorized)
    
    (map-set telepharmacy-sites site-id {
      facility-name: facility-name,
      location: location,
      administrator: tx-sender,
      supervising-pharmacist: supervising-pharmacist,
      machine-id: machine-id,
      active: true,
      registered-at: block-height
    })
    
    (map-set site-administrators site-id tx-sender)
    (var-set site-nonce site-id)
    (ok site-id)
  )
)

(define-public (update-site-status (site-id uint) (active bool))
  (let
    (
      (site (unwrap! (map-get? telepharmacy-sites site-id) err-site-not-found))
    )
    (asserts! (is-eq tx-sender (get administrator site)) err-not-authorized)
    (ok (map-set telepharmacy-sites site-id
      (merge site { active: active })
    ))
  )
)

;; Prescription management functions
(define-public (submit-prescription
    (site-id uint)
    (patient-id (string-ascii 50))
    (prescriber (string-ascii 100))
    (medication (string-ascii 100))
    (dosage (string-ascii 50))
    (quantity uint)
    (is-controlled bool))
  (let
    (
      (prescription-id (+ (var-get prescription-nonce) u1))
      (site (unwrap! (map-get? telepharmacy-sites site-id) err-site-not-found))
      (admin (unwrap! (map-get? site-administrators site-id) err-not-authorized))
    )
    (asserts! (get active site) err-not-authorized)
    (asserts! (is-eq tx-sender admin) err-not-authorized)
    
    (map-set prescriptions prescription-id {
      site-id: site-id,
      patient-id: patient-id,
      prescriber: prescriber,
      medication: medication,
      dosage: dosage,
      quantity: quantity,
      status: status-submitted,
      submitted-at: block-height,
      verified-by: none,
      verified-at: none,
      is-controlled: is-controlled
    })
    
    (var-set prescription-nonce prescription-id)
    (ok prescription-id)
  )
)

(define-public (verify-prescription (prescription-id uint) (approved bool))
  (let
    (
      (prescription (unwrap! (map-get? prescriptions prescription-id) err-prescription-not-found))
      (pharmacist-data (unwrap! (map-get? authorized-pharmacists tx-sender) err-pharmacist-not-authorized))
      (new-status (if approved status-verified status-rejected))
    )
    (asserts! (get authorized pharmacist-data) err-pharmacist-not-authorized)
    (asserts! (is-eq (get status prescription) status-submitted) err-already-verified)
    
    (map-set prescriptions prescription-id
      (merge prescription {
        status: new-status,
        verified-by: (some tx-sender),
        verified-at: (some block-height)
      })
    )
    
    ;; Log compliance for controlled substances
    (if (get is-controlled prescription)
      (begin
        (map-set compliance-logs (+ (var-get compliance-nonce) u1) {
          site-id: (get site-id prescription),
          record-type: "controlled-verification",
          pharmacist: tx-sender,
          timestamp: block-height,
          description: "Controlled substance prescription verified",
          controlled-substance: true
        })
        (var-set compliance-nonce (+ (var-get compliance-nonce) u1))
        (ok prescription-id)
      )
      (ok prescription-id)
    )
  )
)

;; Dispensing functions
(define-public (authorize-dispensing
    (prescription-id uint)
    (machine-id (string-ascii 50))
    (barcode-verified bool))
  (let
    (
      (dispensing-id (+ (var-get dispensing-nonce) u1))
      (prescription (unwrap! (map-get? prescriptions prescription-id) err-prescription-not-found))
      (pharmacist-data (unwrap! (map-get? authorized-pharmacists tx-sender) err-pharmacist-not-authorized))
    )
    (asserts! (get authorized pharmacist-data) err-pharmacist-not-authorized)
    (asserts! (is-eq (get status prescription) status-verified) err-invalid-status)
    
    (map-set dispensing-records dispensing-id {
      prescription-id: prescription-id,
      site-id: (get site-id prescription),
      authorized-by: tx-sender,
      dispensed-at: block-height,
      machine-id: machine-id,
      barcode-verified: barcode-verified,
      patient-counseled: false
    })
    
    (map-set prescriptions prescription-id
      (merge prescription { status: status-dispensed })
    )
    
    (var-set dispensing-nonce dispensing-id)
    (ok dispensing-id)
  )
)

(define-public (confirm-patient-counseling (dispensing-id uint))
  (let
    (
      (record (unwrap! (map-get? dispensing-records dispensing-id) err-prescription-not-found))
      (pharmacist-data (unwrap! (map-get? authorized-pharmacists tx-sender) err-pharmacist-not-authorized))
    )
    (asserts! (get authorized pharmacist-data) err-pharmacist-not-authorized)
    (ok (map-set dispensing-records dispensing-id
      (merge record { patient-counseled: true })
    ))
  )
)

;; Consultation functions
(define-public (schedule-consultation
    (site-id uint)
    (patient-id (string-ascii 50))
    (consultation-type (string-ascii 50))
    (scheduled-time uint))
  (let
    (
      (consultation-id (+ (var-get consultation-nonce) u1))
      (site (unwrap! (map-get? telepharmacy-sites site-id) err-site-not-found))
      (pharmacist-data (unwrap! (map-get? authorized-pharmacists tx-sender) err-pharmacist-not-authorized))
    )
    (asserts! (get authorized pharmacist-data) err-pharmacist-not-authorized)
    (asserts! (get active site) err-not-authorized)
    
    (map-set consultations consultation-id {
      site-id: site-id,
      patient-id: patient-id,
      pharmacist: tx-sender,
      consultation-type: consultation-type,
      scheduled-time: scheduled-time,
      duration: u0,
      status: consultation-scheduled,
      notes: "",
      completed-at: none
    })
    
    (var-set consultation-nonce consultation-id)
    (ok consultation-id)
  )
)

(define-public (complete-consultation
    (consultation-id uint)
    (duration uint)
    (notes (string-ascii 200)))
  (let
    (
      (consultation (unwrap! (map-get? consultations consultation-id) err-consultation-not-found))
    )
    (asserts! (is-eq tx-sender (get pharmacist consultation)) err-not-authorized)
    (asserts! (is-eq (get status consultation) consultation-scheduled) err-invalid-status)
    
    (ok (map-set consultations consultation-id
      (merge consultation {
        duration: duration,
        status: consultation-completed,
        notes: notes,
        completed-at: (some block-height)
      })
    ))
  )
)

;; Compliance functions
(define-public (log-compliance-record
    (site-id uint)
    (record-type (string-ascii 50))
    (description (string-ascii 200))
    (controlled-substance bool))
  (let
    (
      (log-id (+ (var-get compliance-nonce) u1))
      (pharmacist-data (unwrap! (map-get? authorized-pharmacists tx-sender) err-pharmacist-not-authorized))
    )
    (asserts! (get authorized pharmacist-data) err-pharmacist-not-authorized)
    
    (map-set compliance-logs log-id {
      site-id: site-id,
      record-type: record-type,
      pharmacist: tx-sender,
      timestamp: block-height,
      description: description,
      controlled-substance: controlled-substance
    })
    
    (var-set compliance-nonce log-id)
    (ok log-id)
  )
)

;; read only functions
(define-read-only (get-telepharmacy-site (site-id uint))
  (ok (map-get? telepharmacy-sites site-id))
)

(define-read-only (get-prescription (prescription-id uint))
  (ok (map-get? prescriptions prescription-id))
)

(define-read-only (get-consultation (consultation-id uint))
  (ok (map-get? consultations consultation-id))
)

(define-read-only (get-dispensing-record (dispensing-id uint))
  (ok (map-get? dispensing-records dispensing-id))
)

(define-read-only (get-compliance-log (log-id uint))
  (ok (map-get? compliance-logs log-id))
)

(define-read-only (get-pharmacist-info (pharmacist principal))
  (ok (map-get? authorized-pharmacists pharmacist))
)

(define-read-only (is-pharmacist-authorized (pharmacist principal))
  (match (map-get? authorized-pharmacists pharmacist)
    pharmacist-data (ok (get authorized pharmacist-data))
    (ok false)
  )
)

(define-read-only (get-site-administrator (site-id uint))
  (ok (map-get? site-administrators site-id))
)

(define-read-only (get-site-count)
  (ok (var-get site-nonce))
)

(define-read-only (get-prescription-count)
  (ok (var-get prescription-nonce))
)

(define-read-only (get-consultation-count)
  (ok (var-get consultation-nonce))
)

(define-read-only (get-dispensing-count)
  (ok (var-get dispensing-nonce))
)

(define-read-only (get-compliance-log-count)
  (ok (var-get compliance-nonce))
)
