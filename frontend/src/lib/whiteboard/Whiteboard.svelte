<script lang="ts">
	import { untrack } from 'svelte';
	import type { Channel, Socket } from 'phoenix';
	import { drawElement, fontSize, hitTest } from './draw';
	import {
		BOARD_HEIGHT,
		BOARD_WIDTH,
		MAX_POINTS,
		MAX_TEXT,
		type BoardElement,
		type Point,
		type Tool
	} from './types';

	let { socket, convoId, me }: { socket: Socket; convoId: string; me: string } = $props();

	const TOOLS: { id: Tool; label: string }[] = [
		{ id: 'pen', label: 'Pen' },
		{ id: 'line', label: 'Line' },
		{ id: 'arrow', label: 'Arrow' },
		{ id: 'rect', label: 'Rectangle' },
		{ id: 'text', label: 'Text' },
		{ id: 'eraser', label: 'Eraser' }
	];
	const COLORS = [
		{ value: '#1c2233', label: 'Black' },
		{ value: '#d92d20', label: 'Red' },
		{ value: '#e07b00', label: 'Orange' },
		{ value: '#1c8a4b', label: 'Green' },
		{ value: '#4f5fe7', label: 'Blue' },
		{ value: '#9333ea', label: 'Purple' }
	];
	const SIZES = [
		{ value: 3, label: 'Thin' },
		{ value: 6, label: 'Medium' },
		{ value: 12, label: 'Thick' }
	];
	const PREVIEW_INTERVAL = 50;
	const PREVIEW_TTL = 4000;
	const PREVIEW_MAX_POINTS = 200;

	let tool = $state<Tool>('pen');
	let color = $state(COLORS[0].value);
	let size = $state(SIZES[0].value);

	let status = $state<'connecting' | 'joined' | 'unavailable'>('connecting');
	let statusReason = $state('');
	let actionError = $state('');

	let elements = $state.raw<BoardElement[]>([]);
	let draft = $state.raw<BoardElement | null>(null);
	let previews = $state.raw<Record<string, BoardElement>>({});
	let textDraft = $state<{ x: number; y: number; text: string } | null>(null);

	let baseCanvas = $state<HTMLCanvasElement | null>(null);
	let liveCanvas = $state<HTMLCanvasElement | null>(null);
	let stageWidth = $state(0);

	let channel: Channel | null = null;
	// Bumped on every (re)join, so late replies to older pushes can't undo a fresh snapshot.
	let generation = 0;
	const unconfirmed = new Set<string>();
	const previewTimers = new Map<string, ReturnType<typeof setTimeout>>();
	let activePointer: number | null = null;
	let lastPreviewAt = 0;

	let joined = $derived(status === 'joined');
	let scale = $derived(stageWidth / BOARD_WIDTH);
	let canUndo = $derived(elements.some((el) => el.user_id === me));

	function reasonText(resp: unknown, fallback: string): string {
		const reason = (resp as { reason?: unknown } | undefined)?.reason;
		return typeof reason === 'string' && reason ? reason : fallback;
	}

	function removePreview(userId: string) {
		clearTimeout(previewTimers.get(userId));
		previewTimers.delete(userId);
		if (userId in previews) {
			const next = { ...previews };
			delete next[userId];
			previews = next;
		}
	}

	function clearPreviews() {
		for (const timer of previewTimers.values()) clearTimeout(timer);
		previewTimers.clear();
		previews = {};
	}

	function upsert(el: BoardElement) {
		elements = [...elements.filter((item) => item.id !== el.id), el];
	}

	function cancelDraft() {
		draft = null;
		activePointer = null;
	}

	function joinBoard() {
		status = 'connecting';
		statusReason = '';
		const next = socket.channel(`board:${convoId}`, {});
		channel = next;

		next.on('element_added', (payload: { element: BoardElement }) => {
			upsert(payload.element);
			if (payload.element.user_id) removePreview(payload.element.user_id);
		});
		next.on('element_deleted', (payload: { id: string }) => {
			elements = elements.filter((el) => el.id !== payload.id);
		});
		next.on('board_cleared', () => {
			elements = [];
			clearPreviews();
		});
		next.on(
			'element_preview',
			(payload: { user_id: string; element: BoardElement | null }) => {
				const userId = payload.user_id;
				if (!payload.element) {
					removePreview(userId);
					return;
				}
				clearTimeout(previewTimers.get(userId));
				previews = { ...previews, [userId]: payload.element };
				previewTimers.set(
					userId,
					setTimeout(() => removePreview(userId), PREVIEW_TTL)
				);
			}
		);
		next.onError(() => {
			if (channel !== next) return;
			status = 'connecting';
			cancelDraft();
			clearPreviews();
		});

		// Phoenix rejoins by itself after a dropped connection and runs this callback again.
		next
			.join()
			.receive('ok', (resp: { elements?: BoardElement[] } | undefined) => {
				if (channel !== next) return;
				const snapshot = resp?.elements ?? [];
				const saved = new Set(snapshot.map((el) => el.id));
				if ([...unconfirmed].some((id) => !saved.has(id))) {
					actionError = 'The connection dropped and your last drawing was not saved.';
				}
				unconfirmed.clear();
				generation++;
				elements = snapshot;
				status = 'joined';
			})
			.receive('error', (resp: unknown) => {
				if (channel !== next) return;
				channel = null;
				next.leave();
				status = 'unavailable';
				statusReason = reasonText(resp, 'could not join');
			});
	}

	function leaveBoard() {
		const current = channel;
		channel = null;
		current?.leave();
		cancelDraft();
		clearPreviews();
	}

	$effect(() => {
		void socket;
		void convoId;
		untrack(joinBoard);
		return () => untrack(leaveBoard);
	});

	/** Pushes a change that is already shown locally; `rollback` reverts it if the server refuses. */
	function pushChange(
		event: string,
		payload: Record<string, unknown>,
		failure: string,
		rollback: () => void,
		confirmed?: () => void
	) {
		if (!channel) return;
		const sentIn = generation;
		const fail = (message: string) => {
			if (sentIn !== generation) return;
			rollback();
			actionError = message;
		};
		channel
			.push(event, payload)
			.receive('ok', () => {
				if (sentIn === generation) confirmed?.();
			})
			.receive('error', (resp: unknown) => fail(`${failure}: ${reasonText(resp, 'server error')}`))
			.receive('timeout', () => fail(`${failure}: the server did not respond`));
	}

	function addElement(el: BoardElement) {
		actionError = '';
		unconfirmed.add(el.id);
		upsert({ ...el, user_id: me });
		pushChange(
			'add_element',
			{ element: el },
			'Could not save drawing',
			() => {
				unconfirmed.delete(el.id);
				elements = elements.filter((item) => item.id !== el.id);
			},
			() => unconfirmed.delete(el.id)
		);
	}

	function deleteElement(el: BoardElement) {
		actionError = '';
		const index = elements.indexOf(el);
		unconfirmed.delete(el.id);
		elements = elements.filter((item) => item.id !== el.id);
		pushChange('delete_element', { id: el.id }, 'Could not delete', () => {
			elements = [...elements.slice(0, index), el, ...elements.slice(index)];
		});
	}

	function undo() {
		const mine = elements.findLast((el) => el.user_id === me);
		if (joined && mine) deleteElement(mine);
	}

	function clearBoard() {
		if (!joined || !confirm('Clear the whiteboard for everyone?')) return;
		actionError = '';
		const previous = elements;
		unconfirmed.clear();
		elements = [];
		pushChange('clear_board', {}, 'Could not clear the board', () => {
			elements = [...previous, ...elements];
		});
	}

	function sendPreview(el: BoardElement | null) {
		if (!joined || !channel) return;
		const now = Date.now();
		if (el && now - lastPreviewAt < PREVIEW_INTERVAL) return;
		lastPreviewAt = now;

		let element = el;
		if (el?.type === 'pen' && el.data.points.length > PREVIEW_MAX_POINTS) {
			// Thin out long strokes: the full stroke is sent when it is finished.
			const { points } = el.data;
			const step = Math.ceil(points.length / PREVIEW_MAX_POINTS);
			element = {
				...el,
				data: { points: points.filter((_, i) => i % step === 0 || i === points.length - 1) }
			};
		}
		channel.push('preview_element', { element });
	}

	function toBoard(event: MouseEvent): Point {
		const rect = liveCanvas!.getBoundingClientRect();
		const x = ((event.clientX - rect.left) / rect.width) * BOARD_WIDTH;
		const y = ((event.clientY - rect.top) / rect.height) * BOARD_HEIGHT;
		return [
			Math.round(Math.max(0, Math.min(BOARD_WIDTH, x))),
			Math.round(Math.max(0, Math.min(BOARD_HEIGHT, y)))
		];
	}

	function newPen(points: Point[]): BoardElement {
		return { id: crypto.randomUUID(), type: 'pen', color, size, data: { points } };
	}

	function eraseAt([x, y]: Point) {
		const ctx = liveCanvas?.getContext('2d');
		if (!ctx) return;
		const hit = elements.findLast((el) => hitTest(ctx, el, x, y));
		if (hit) deleteElement(hit);
	}

	function handlePointerDown(event: PointerEvent) {
		if (!joined || activePointer !== null || event.button !== 0 || tool === 'text') return;
		activePointer = event.pointerId;
		liveCanvas!.setPointerCapture(event.pointerId);
		const point = toBoard(event);

		if (tool === 'eraser') {
			eraseAt(point);
		} else if (tool === 'pen') {
			draft = newPen([point]);
		} else {
			const [x, y] = point;
			draft = {
				id: crypto.randomUUID(),
				type: tool,
				color,
				size,
				data: { x1: x, y1: y, x2: x, y2: y }
			};
		}
	}

	function handlePointerMove(event: PointerEvent) {
		if (event.pointerId !== activePointer) return;
		if (!draft) {
			if (tool === 'eraser') eraseAt(toBoard(event));
			return;
		}

		if (draft.type === 'pen') {
			const coalesced = event.getCoalescedEvents?.() ?? [];
			for (const move of coalesced.length ? coalesced : [event]) {
				const point = toBoard(move);
				const points: Point[] = draft.data.points;
				const last = points[points.length - 1];
				if (Math.hypot(point[0] - last[0], point[1] - last[1]) < 2) continue;
				if (points.length >= MAX_POINTS) {
					addElement(draft);
					draft = newPen([last, point]) as typeof draft;
				} else {
					points.push(point);
				}
			}
			draft = { ...draft };
		} else if (draft.type !== 'text') {
			const [x2, y2] = toBoard(event);
			draft = { ...draft, data: { ...draft.data, x2, y2 } };
		}
		sendPreview(draft);
	}

	function handlePointerUp(event: PointerEvent) {
		if (event.pointerId !== activePointer) return;
		const finished = draft;
		cancelDraft();
		if (!finished || !joined) return;

		if (finished.type !== 'pen' && finished.type !== 'text') {
			const { x1, y1, x2, y2 } = finished.data;
			if (Math.hypot(x2 - x1, y2 - y1) < 4) {
				sendPreview(null);
				return;
			}
		}
		addElement(finished);
	}

	function handlePointerCancel(event: PointerEvent) {
		if (event.pointerId !== activePointer) return;
		if (draft) sendPreview(null);
		cancelDraft();
	}

	// Text opens on click, not pointerdown: the mousedown in between would blur the new input.
	function handleClick(event: MouseEvent) {
		if (!joined || tool !== 'text') return;
		const [x, y] = toBoard(event);
		textDraft = { x, y, text: '' };
	}

	function commitText() {
		if (!textDraft || !joined) return;
		const { x, y } = textDraft;
		const text = textDraft.text.trim();
		textDraft = null;
		if (text) {
			addElement({ id: crypto.randomUUID(), type: 'text', color, size, data: { x, y, text } });
		}
	}

	function handleTextKey(event: KeyboardEvent) {
		if (event.isComposing) return;
		if (event.key === 'Enter') {
			event.preventDefault();
			commitText();
		} else if (event.key === 'Escape') {
			textDraft = null;
		}
	}

	function focusInput(node: HTMLInputElement) {
		node.focus();
	}

	function paint(canvas: HTMLCanvasElement | null, width: number, items: BoardElement[]) {
		const ctx = canvas?.getContext('2d');
		if (!canvas || !ctx || !width) return;
		const pixelWidth = Math.round(width * (window.devicePixelRatio || 1));
		const pixelHeight = Math.round((pixelWidth * BOARD_HEIGHT) / BOARD_WIDTH);
		if (canvas.width !== pixelWidth || canvas.height !== pixelHeight) {
			canvas.width = pixelWidth;
			canvas.height = pixelHeight;
		}
		const ratio = pixelWidth / BOARD_WIDTH;
		ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
		ctx.clearRect(0, 0, BOARD_WIDTH, BOARD_HEIGHT);
		for (const el of items) drawElement(ctx, el);
	}

	// Saved elements and in-progress strokes use separate canvases, so drawing
	// doesn't repaint the whole board on every pointer move.
	$effect(() => paint(baseCanvas, stageWidth, elements));
	$effect(() => {
		const live = Object.values(previews);
		paint(liveCanvas, stageWidth, draft ? [...live, draft] : live);
	});
</script>

<section class="board" aria-label="Whiteboard">
	<div class="toolbar">
		<div class="group" role="group" aria-label="Tool">
			{#each TOOLS as item (item.id)}
				<button
					type="button"
					class="tool"
					aria-pressed={tool === item.id}
					disabled={!joined}
					onclick={() => (tool = item.id)}
				>
					{item.label}
				</button>
			{/each}
		</div>

		<div class="group" role="group" aria-label="Colour">
			{#each COLORS as item (item.value)}
				<button
					type="button"
					class="swatch"
					style:--swatch={item.value}
					aria-label={item.label}
					title={item.label}
					aria-pressed={color === item.value}
					disabled={!joined}
					onclick={() => (color = item.value)}
				></button>
			{/each}
		</div>

		<div class="group" role="group" aria-label="Size">
			{#each SIZES as item (item.value)}
				<button
					type="button"
					class="tool"
					aria-pressed={size === item.value}
					disabled={!joined}
					onclick={() => (size = item.value)}
				>
					{item.label}
				</button>
			{/each}
		</div>

		<div class="group end">
			<button type="button" class="tool" disabled={!joined || !canUndo} onclick={undo}>Undo</button>
			<button
				type="button"
				class="tool"
				disabled={!joined || elements.length === 0}
				onclick={clearBoard}
			>
				Clear
			</button>
		</div>
	</div>

	{#if status === 'connecting'}
		<p class="status" role="status">Connecting to whiteboard…</p>
	{:else if status === 'unavailable'}
		<p class="status" role="status">
			Whiteboard unavailable: {statusReason}.
			<button type="button" class="retry" onclick={joinBoard}>Try again</button>
		</p>
	{/if}
	{#if actionError}
		<p class="status failed" role="alert">{actionError}</p>
	{/if}

	<div
		class="stage"
		bind:clientWidth={stageWidth}
		style:aspect-ratio="{BOARD_WIDTH} / {BOARD_HEIGHT}"
	>
		<canvas bind:this={baseCanvas}></canvas>
		<canvas
			bind:this={liveCanvas}
			class={['live', { disabled: !joined, text: tool === 'text' }]}
			aria-label="Drawing area"
			onpointerdown={handlePointerDown}
			onpointermove={handlePointerMove}
			onpointerup={handlePointerUp}
			onpointercancel={handlePointerCancel}
			onclick={handleClick}
		></canvas>
		{#if textDraft}
			<input
				{@attach focusInput}
				type="text"
				aria-label="Whiteboard text"
				maxlength={MAX_TEXT}
				bind:value={textDraft.text}
				onkeydown={handleTextKey}
				onblur={commitText}
				style:left="{textDraft.x * scale}px"
				style:top="{textDraft.y * scale}px"
				style:max-width="{Math.max(60, (BOARD_WIDTH - textDraft.x) * scale)}px"
				style:font-size="{fontSize(size) * scale}px"
				style:color
			/>
		{/if}
	</div>
</section>

<style>
	.board {
		min-width: 0;
		background: #fff;
		border: 1px solid #e1e5f0;
		border-radius: 14px;
		box-shadow: 0 8px 24px rgba(30, 41, 70, 0.05);
		overflow: hidden;
	}

	.toolbar {
		display: flex;
		flex-wrap: wrap;
		gap: 0.5rem 1rem;
		padding: 0.6rem 0.75rem;
		border-bottom: 1px solid #e8ebf3;
	}

	.group {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0.3rem;
	}

	.group.end {
		margin-left: auto;
	}

	.tool {
		border: 1px solid #d4d9e6;
		border-radius: 8px;
		background: #fff;
		color: #2a334d;
		padding: 0.35rem 0.6rem;
		font: inherit;
		font-size: 0.8rem;
		font-weight: 600;
		cursor: pointer;
	}

	.tool:hover:not(:disabled) {
		background: #f2f4fa;
	}

	.tool[aria-pressed='true'] {
		border-color: #4f5fe7;
		background: #eef1ff;
		color: #3f4fd4;
	}

	.swatch {
		width: 26px;
		height: 26px;
		padding: 0;
		border: 3px solid #fff;
		border-radius: 50%;
		background: var(--swatch);
		cursor: pointer;
	}

	.swatch[aria-pressed='true'] {
		box-shadow: 0 0 0 2px var(--swatch);
	}

	button:focus-visible {
		outline: 2px solid #4f5fe7;
		outline-offset: 2px;
	}

	button:disabled {
		opacity: 0.5;
		cursor: default;
	}

	.status {
		margin: 0;
		padding: 0.5rem 0.75rem;
		font-size: 0.82rem;
		color: #6b7387;
		background: #fafbff;
		border-bottom: 1px solid #e8ebf3;
	}

	.status.failed {
		color: #a32424;
		background: #fdecec;
	}

	.retry {
		border: none;
		background: none;
		padding: 0;
		font: inherit;
		color: #4f5fe7;
		text-decoration: underline;
		cursor: pointer;
	}

	.stage {
		position: relative;
		width: 100%;
		overflow: hidden;
	}

	canvas {
		position: absolute;
		inset: 0;
		width: 100%;
		height: 100%;
	}

	.live {
		touch-action: none;
		cursor: crosshair;
	}

	.live.text {
		cursor: text;
	}

	.live.disabled {
		cursor: not-allowed;
	}

	.stage input {
		position: absolute;
		transform: translateY(-50%);
		width: 16rem;
		margin: 0;
		padding: 0;
		border: none;
		outline: 1px dashed #4f5fe7;
		background: rgba(255, 255, 255, 0.85);
		font-family: ui-sans-serif, system-ui, sans-serif;
		line-height: 1.25;
	}
</style>
