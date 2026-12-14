import { registerPlugin } from '@capacitor/core';

export interface RtmpStartOptions {
  url: string;
  key: string;
  video?: { codec?: string; width?: number; height?: number; fps?: number; bitrate?: number };
  audio?: { codec?: string; bitrate?: number; sampleRate?: number; channels?: number };
  cameraFacing?: 'user' | 'environment';
  overlay?: Record<string, unknown>;
}

export interface RtmpPublisherPlugin {
  start(options: RtmpStartOptions): Promise<{ state?: string; codec?: string; message?: string }>;
  stop(): Promise<{ state?: string; message?: string }>;
  updateOverlay(options: { overlay?: Record<string, unknown> }): Promise<void>;
  getCapabilities(): Promise<Record<string, unknown>>;
  isAudioReady(): Promise<{ ready: boolean; muted: boolean }>;
  setMicMuted(options: { muted: boolean }): Promise<{ message?: string; audioReady?: boolean }>;
  switchCamera(): Promise<{ message?: string }>;
  getMicLevel(): Promise<{ level: number }>;
}

const RtmpPublisher = registerPlugin<RtmpPublisherPlugin>('RtmpPublisher');
export { RtmpPublisher };
