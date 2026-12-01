"""Domain-level error types shared across service, API, and PWA layers."""


class DomainError(Exception):
    """Base exception for domain and business-rule failures."""


class NotFoundError(DomainError):
    """Raised when a requested domain entity does not exist."""


class ConflictError(DomainError):
    """Raised when an operation violates a uniqueness or state constraint."""


class ResourceInUseError(ConflictError):
    """Raised when attempting to hard-delete an entity referenced by transactions."""


class ValidationError(DomainError):
    """Raised when domain input validation fails."""
