;; Digital Identity Verification System
;; A decentralized credential issuance and validation system

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u1001))
(define-constant ERR_NOT_FOUND (err u1002))
(define-constant ERR_ALREADY_EXISTS (err u1003))
(define-constant ERR_INVALID_CREDENTIAL (err u1004))
(define-constant ERR_EXPIRED_CREDENTIAL (err u1005))
(define-constant ERR_INVALID_AUTHORITY (err u1006))
(define-constant ERR_CREDENTIAL_REVOKED (err u1007))

;; Data Variables
(define-data-var next-credential-id uint u1)
(define-data-var contract-admin principal CONTRACT_OWNER)

;; Data Maps
(define-map identities 
    principal 
    {
        verified: bool,
        registration-time: uint,
        verification-count: uint,
        status: (string-ascii 20)
    }
)

(define-map credentials 
    uint 
    {
        id: uint,
        holder: principal,
        issuer: principal,
        credential-hash: (buff 32),
        issued-at: uint,
        expires-at: uint,
        credential-type: (string-ascii 50),
        status: (string-ascii 20),
        verification-count: uint
    }
)

(define-map authorities 
    principal 
    {
        authorized: bool,
        authorization-time: uint,
        credentials-issued: uint,
        authority-level: uint,
        status: (string-ascii 20)
    }
)

(define-map credential-verifications 
    {credential-id: uint, verifier: principal} 
    {
        verified-at: uint,
        verification-result: bool,
        verification-notes: (string-ascii 100)
    }
)

(define-map identity-credentials 
    {identity: principal, credential-id: uint}
    bool
)

;; Read-only functions
(define-read-only (get-identity (identity principal))
    (map-get? identities identity)
)

(define-read-only (get-credential (credential-id uint))
    (map-get? credentials credential-id)
)

(define-read-only (get-authority (authority principal))
    (map-get? authorities authority)
)

(define-read-only (is-verified-identity (identity principal))
    (match (map-get? identities identity)
        identity-data (get verified identity-data)
        false
    )
)

(define-read-only (is-authorized-authority (authority principal))
    (match (map-get? authorities authority)
        authority-data (get authorized authority-data)
        false
    )
)

(define-read-only (get-credential-verification (credential-id uint) (verifier principal))
    (map-get? credential-verifications {credential-id: credential-id, verifier: verifier})
)

(define-read-only (is-credential-valid (credential-id uint))
    (match (get-credential credential-id)
        credential-data 
        (and 
            (is-eq (get status credential-data) "active")
            (> (get expires-at credential-data) stacks-block-height)
        )
        false
    )
)

(define-read-only (get-next-credential-id)
    (var-get next-credential-id)
)

(define-read-only (get-contract-admin)
    (var-get contract-admin)
)

;; Private functions
(define-private (is-contract-admin)
    (is-eq tx-sender (var-get contract-admin))
)

;; Public functions
(define-public (register-identity (identity principal))
    (let 
        (
            (existing-identity (map-get? identities identity))
        )
        (asserts! (is-none existing-identity) ERR_ALREADY_EXISTS)
        (map-set identities identity {
            verified: false,
            registration-time: stacks-block-height,
            verification-count: u0,
            status: "pending"
        })
        (ok true)
    )
)

(define-public (verify-identity (identity principal))
    (let 
        (
            (existing-identity (unwrap! (map-get? identities identity) ERR_NOT_FOUND))
        )
        (asserts! (is-contract-admin) ERR_UNAUTHORIZED)
        (map-set identities identity {
            verified: true,
            registration-time: (get registration-time existing-identity),
            verification-count: (+ (get verification-count existing-identity) u1),
            status: "verified"
        })
        (ok true)
    )
)

(define-public (authorize-authority (authority principal) (level uint))
    (let 
        (
            (existing-authority (map-get? authorities authority))
        )
        (asserts! (is-contract-admin) ERR_UNAUTHORIZED)
        (asserts! (is-none existing-authority) ERR_ALREADY_EXISTS)
        (map-set authorities authority {
            authorized: true,
            authorization-time: stacks-block-height,
            credentials-issued: u0,
            authority-level: level,
            status: "active"
        })
        (ok true)
    )
)

(define-public (revoke-authority (authority principal))
    (let 
        (
            (existing-authority (unwrap! (map-get? authorities authority) ERR_NOT_FOUND))
        )
        (asserts! (is-contract-admin) ERR_UNAUTHORIZED)
        (map-set authorities authority {
            authorized: false,
            authorization-time: (get authorization-time existing-authority),
            credentials-issued: (get credentials-issued existing-authority),
            authority-level: (get authority-level existing-authority),
            status: "revoked"
        })
        (ok true)
    )
)

(define-public (issue-credential 
    (holder principal) 
    (credential-hash (buff 32)) 
    (credential-type (string-ascii 50))
    (validity-period uint)
)
    (let 
        (
            (credential-id (var-get next-credential-id))
            (issuer-authority (unwrap! (map-get? authorities tx-sender) ERR_INVALID_AUTHORITY))
            (holder-identity (unwrap! (map-get? identities holder) ERR_NOT_FOUND))
        )
        (asserts! (get authorized issuer-authority) ERR_UNAUTHORIZED)
        (asserts! (get verified holder-identity) ERR_INVALID_CREDENTIAL)
        (asserts! (is-eq (get status issuer-authority) "active") ERR_INVALID_AUTHORITY)
        
        ;; Create the credential
        (map-set credentials credential-id {
            id: credential-id,
            holder: holder,
            issuer: tx-sender,
            credential-hash: credential-hash,
            issued-at: stacks-block-height,
            expires-at: (+ stacks-block-height validity-period),
            credential-type: credential-type,
            status: "active",
            verification-count: u0
        })
        
        ;; Link credential to identity
        (map-set identity-credentials {identity: holder, credential-id: credential-id} true)
        
        ;; Update issuer statistics
        (map-set authorities tx-sender {
            authorized: (get authorized issuer-authority),
            authorization-time: (get authorization-time issuer-authority),
            credentials-issued: (+ (get credentials-issued issuer-authority) u1),
            authority-level: (get authority-level issuer-authority),
            status: (get status issuer-authority)
        })
        
        ;; Increment credential ID counter
        (var-set next-credential-id (+ credential-id u1))
        
        (ok credential-id)
    )
)

(define-public (verify-credential (credential-id uint) (verification-notes (string-ascii 100)))
    (let 
        (
            (credential-data (unwrap! (map-get? credentials credential-id) ERR_NOT_FOUND))
            (verification-key {credential-id: credential-id, verifier: tx-sender})
        )
        (asserts! (is-credential-valid credential-id) ERR_EXPIRED_CREDENTIAL)
        
        ;; Record the verification
        (map-set credential-verifications verification-key {
            verified-at: stacks-block-height,
            verification-result: true,
            verification-notes: verification-notes
        })
        
        ;; Update credential verification count
        (map-set credentials credential-id {
            id: (get id credential-data),
            holder: (get holder credential-data),
            issuer: (get issuer credential-data),
            credential-hash: (get credential-hash credential-data),
            issued-at: (get issued-at credential-data),
            expires-at: (get expires-at credential-data),
            credential-type: (get credential-type credential-data),
            status: (get status credential-data),
            verification-count: (+ (get verification-count credential-data) u1)
        })
        
        (ok true)
    )
)

(define-public (revoke-credential (credential-id uint))
    (let 
        (
            (credential-data (unwrap! (map-get? credentials credential-id) ERR_NOT_FOUND))
        )
        (asserts! 
            (or 
                (is-eq tx-sender (get issuer credential-data))
                (is-contract-admin)
            ) 
            ERR_UNAUTHORIZED
        )
        
        (map-set credentials credential-id {
            id: (get id credential-data),
            holder: (get holder credential-data),
            issuer: (get issuer credential-data),
            credential-hash: (get credential-hash credential-data),
            issued-at: (get issued-at credential-data),
            expires-at: (get expires-at credential-data),
            credential-type: (get credential-type credential-data),
            status: "revoked",
            verification-count: (get verification-count credential-data)
        })
        
        (ok true)
    )
)

(define-public (transfer-admin (new-admin principal))
    (begin
        (asserts! (is-contract-admin) ERR_UNAUTHORIZED)
        (var-set contract-admin new-admin)
        (ok true)
    )
)

;; title: digital-identity
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

