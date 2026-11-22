import type { NextFunction, Request, Response } from 'express';
import type { ZodTypeAny, z } from 'zod';

/** Validates and REPLACES req.body/query/params with parsed (typed, stripped) values. */
export const validate =
  <B extends ZodTypeAny, Q extends ZodTypeAny, Pa extends ZodTypeAny>(s: { body?: B; query?: Q; params?: Pa }) =>
  (req: Request, _res: Response, next: NextFunction) => {
    try {
      if (s.body) req.body = s.body.parse(req.body) as z.infer<B>;
      if (s.query) (req as unknown as { query: unknown }).query = s.query.parse(req.query);
      if (s.params) req.params = s.params.parse(req.params);
      next();
    } catch (e) {
      next(e);
    }
  };
