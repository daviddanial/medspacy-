import type { Server as HttpServer } from 'node:http';
import { Server } from 'socket.io';
import jwt from 'jsonwebtoken';
import { env } from '../../config/env.js';
import { loadAuthUser } from '../../middleware/auth.js';
import { P } from '../../middleware/permissions.js';

let io: Server | null = null;

/**
 * Socket.IO namespace /fleet. Only users with gps.live.read join the "fleet" room.
 * Drivers never receive other vehicles' positions.
 */
export function initRealtime(server: HttpServer) {
  io = new Server(server, { path: '/ws', cors: { origin: env.CORS_ORIGINS.split(',').filter(Boolean) } });
  const fleet = io.of('/fleet');
  fleet.use(async (socket, next) => {
    try {
      const token = socket.handshake.auth?.token as string | undefined;
      if (!token) return next(new Error('UNAUTHENTICATED'));
      const { sub } = jwt.verify(token, env.JWT_ACCESS_SECRET, { algorithms: ['HS256'] }) as { sub: string };
      const user = await loadAuthUser(sub);
      if (!user || !user.permissions.has(P.GPS_LIVE_READ)) return next(new Error('FORBIDDEN'));
      socket.data.userId = user.id;
      next();
    } catch { next(new Error('UNAUTHENTICATED')); }
  });
  fleet.on('connection', (socket) => {
    socket.join('fleet');
    socket.on('watch:vehicle', (vehicleId: string) => socket.join(`vehicle:${vehicleId}`));
  });
}

export interface LivePositionEvent {
  vehicleId: string | null;
  driverId: string | null;
  jobId: string | null;
  source: 'PHONE' | 'DEVICE';
  lat: number;
  lng: number;
  speedKmh?: number | null;
  heading?: number | null;
  accuracyM?: number | null;
  recordedAt: string;
}

export function emitPosition(e: LivePositionEvent) {
  io?.of('/fleet').to('fleet').emit('position', e);
  if (e.vehicleId) io?.of('/fleet').to(`vehicle:${e.vehicleId}`).emit('vehicle:position', e);
}

export function emitAlert(alert: unknown) {
  io?.of('/fleet').to('fleet').emit('alert', alert);
}
