export class AppError extends Error {
  constructor(
    public readonly status: number,
    public readonly code: string,
    message: string,
    public readonly details?: unknown,
  ) {
    super(message);
  }
}

export const NotFound = (what: string) => new AppError(404, 'NOT_FOUND', `${what} not found`);
export const Forbidden = (msg = 'You do not have permission to perform this action') => new AppError(403, 'FORBIDDEN', msg);
export const Conflict = (code: string, msg: string, details?: unknown) => new AppError(409, code, msg, details);
export const BadRequest = (code: string, msg: string, details?: unknown) => new AppError(400, code, msg, details);
