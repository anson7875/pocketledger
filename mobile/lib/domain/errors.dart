/// Base exception for domain and business-rule failures.
class DomainError implements Exception {
  const DomainError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Raised when a requested domain entity does not exist.
class NotFoundError extends DomainError {
  const NotFoundError(super.message);
}

/// Raised when an operation violates a uniqueness or state constraint.
class ConflictError extends DomainError {
  const ConflictError(super.message);
}

/// Raised when attempting to hard-delete an entity referenced by transactions.
class ResourceInUseError extends ConflictError {
  const ResourceInUseError(super.message);
}

/// Raised when domain input validation fails.
class ValidationError extends DomainError {
  const ValidationError(super.message);
}
