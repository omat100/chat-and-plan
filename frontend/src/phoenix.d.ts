declare module 'phoenix' {
	export interface Push {
		receive(status: string, callback: (response?: any) => void): Push;
	}

	export class Channel {
		join(timeout?: number): Push;
		leave(timeout?: number): Push;
		push(event: string, payload?: Record<string, unknown>, timeout?: number): Push;
		on(event: string, callback: (payload: any) => void): void;
		onClose(callback: (payload: any) => void): void;
		onError(callback: (payload: any) => void): void;
	}

	export class Socket {
		constructor(endpoint: string, opts?: Record<string, unknown>);
		connect(): void;
		disconnect(callback?: () => void, code?: number, reason?: string): void;
		isConnected(): boolean;
		onOpen(callback: () => void): void;
		onClose(callback: (event: CloseEvent) => void): void;
		onError(callback: (error: unknown) => void): void;
		channel(topic: string, params?: Record<string, unknown>): Channel;
	}
}
