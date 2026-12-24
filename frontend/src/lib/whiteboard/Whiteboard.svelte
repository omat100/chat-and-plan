<script lang="ts">
	import { untrack } from 'svelte';
	import type { Channel, Socket } from 'phoenix';
	import {
		bounds,
		constrain,
		contains,
		drawElement,
		drawSelection,
		fontSize,
		hitTest,
		translate
	} from './draw';
	import { invert, type Step } from './history';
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

	// Drives both the toolbar and the keyboard shortcuts. Icons are drawn on a 20x20 grid.
	const TOOLS: { id: Tool; label: string; key: string; icon: string; hint: string }[] = [
		{
			id: 'select',
			label: 'Select',
			key: 'v',
			icon: 'M5 3l10 6.5-4.5 1L8 15z',
			hint: 'Click a drawing to select it, then drag to move it. Press Delete to remove it.'
		},
		{
			id: 'pen',
			label: 'Pen',
			key: 'p',
			icon: 'M4 16l1-4 8.5-8.5 3 3L8 15zM11.5 5.5l3 3',
			hint: 'Drag to draw.'
		},
		{
			id: 'line',
			label: 'Line',
			key: 'l',
			icon: 'M4 16L16 4',
			hint: 'Drag to draw a line. Hold Shift to keep it straight.'
		},
		{
			id: 'arrow',
			label: 'Arrow',
			key: 'a',
			icon: 'M4 16L16 4M9 4h7v7',
			hint: 'Drag to draw an arrow. Hold Shift to keep it straight.'
		},
		{
			id: 'rect',
			label: 'Rectangle',
			key: 'r',
			icon: 'M3.5 5h13v10h-13z',
			hint: 'Drag to draw a rectangle. Hold Shift for a square.'
		},
		{
			id: 'text',
			label: 'Text',
			key: 't',
			icon: 'M4.5 6.5V4h11v2.5M10 4v12M8 16h4',
			hint: 'Click where the text should go. Press Enter to save it or Esc to cancel.'
		},
		{
			id: 'eraser',
			label: 'Eraser',
			key: 'e',
			icon: 'M8 16l-4.5-4.5 8-8 5 5L9 16zM7.5 7.5l5 5M8 16h8.5',
			hint: 'Click or drag over drawings to erase them.'
		}
	];
	const ICONS = {
		undo: 'M7 4L3.5 7.5 7 11M3.5 7.5H12a4 4 0 010 8H8',
		redo: 'M13 4l3.5 3.5L13 11M16.5 7.5H8a4 4 0 000 8h4',
		clear: 'M4 5.5h12M8 5.5V3.5h4v2M5.5 5.5l.8 11h7.4l.8-11M8.5 8.5v5M11.5 8.5v5',
		expand: 'M4 8V4h4M12 4h4v4M16 12v4h-4M8 16H4v-4',
		collapse: 'M8 4v4H4M16 8h-4V4M12 16v-4h4M4 12h4v4'
	};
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

	let selectedId = $state<string | null>(null);
	let hovering = $state(false);
	let fullscreen = $state(false);
	let undoStack = $state.raw<Step[]>([]);
	let redoStack = $state.raw<Step[]>([]);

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
	let lastPoint: Point = [0, 0];
	// Set while dragging a saved element; `draft` then holds its moved copy.
	let moving: { original: BoardElement; from: Point } | null = null;
	let erased: Step = [];

	let joined = $derived(status === 'joined');
	let scale = $derived(stageWidth / BOARD_WIDTH);
	let selected = $derived(elements.find((el) => el.id === selectedId) ?? null);
	let hint = $derived(TOOLS.find((item) => item.id === tool)?.hint);
	// A moving element is shown on the live canvas, so its saved copy is hidden.
	// Joined into a string so the base canvas only repaints when the ids change.
	let liveIds = $derived(
		[...Object.values(previews), ...(draft ? [draft] : [])].map((el) => el.id).join(' ')
	);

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

	function replace(el: BoardElement) {
		elements = elements.map((item) => (item.id === el.id ? el : item));
	}

	/** Forgets live drawings of elements that no longer exist. */
	function dropLive(isGone: (id: string) => boolean) {
		for (const [userId, el] of Object.entries(previews)) {
			if (isGone(el.id)) removePreview(userId);
		}
		if (moving && isGone(moving.original.id)) cancelDraft();
	}

	function cancelDraft() {
		draft = null;
		moving = null;
		activePointer = null;
		if (erased.length) {
			record(erased);
			erased = [];
		}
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
			dropLive((id) => id === payload.id);
		});
		next.on('element_updated', (payload: { user_id: string; element: BoardElement }) => {
			replace(payload.element);
			removePreview(payload.user_id);
		});
		next.on('board_cleared', () => {
			const cleared = new Set(elements.map((el) => el.id));
			elements = [];
			dropLive((id) => cleared.has(id));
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

	function addElement({ user_id: _, ...el }: BoardElement) {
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

	function moveElement(before: BoardElement, after: BoardElement) {
		actionError = '';
		replace(after);
		pushChange('update_element', { id: after.id, data: after.data }, 'Could not move drawing', () =>
			replace(before)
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

	function record(step: Step) {
		undoStack = [...undoStack, step];
		redoStack = [];
	}

	/** Returns false if there was nothing left to change, e.g. someone else deleted it. */
	function apply(step: Step): boolean {
		let changed = false;
		for (const change of step) {
			const id = change.kind === 'move' ? change.after.id : change.el.id;
			const current = elements.find((el) => el.id === id);
			if (change.kind === 'add') {
				if (current) continue;
				addElement(change.el);
			} else {
				if (!current) continue;
				if (change.kind === 'delete') deleteElement(current);
				else moveElement(current, { ...change.after, user_id: current.user_id });
			}
			changed = true;
		}
		return changed;
	}

	function undo() {
		if (!joined || activePointer !== null) return;
		for (let step = undoStack.at(-1); step; step = undoStack.at(-1)) {
			undoStack = undoStack.slice(0, -1);
			if (apply(invert(step))) {
				redoStack = [...redoStack, step];
				return;
			}
		}
	}

	function redo() {
		if (!joined || activePointer !== null) return;
		for (let step = redoStack.at(-1); step; step = redoStack.at(-1)) {
			redoStack = redoStack.slice(0, -1);
			if (apply(step)) {
				undoStack = [...undoStack, step];
				return;
			}
		}
	}

	function deleteSelected() {
		if (!joined || !selected) return;
		record([{ kind: 'delete', el: selected }]);
		deleteElement(selected);
	}

	function pickTool(next: Tool) {
		tool = next;
		selectedId = null;
		hovering = false;
	}

	function clearBoard() {
		if (!joined || !confirm('Clear the whiteboard for everyone?')) return;
		actionError = '';
		const previous = elements;
		unconfirmed.clear();
		elements = [];
		undoStack = [];
		redoStack = [];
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
		if (!hit) return;
		erased.push({ kind: 'delete', el: hit });
		deleteElement(hit);
	}

	/** Erases along the whole path, so a fast swipe can't jump over thin lines. */
	function eraseTo(point: Point) {
		const [x, y] = lastPoint;
		const [dx, dy] = [point[0] - x, point[1] - y];
		const steps = Math.max(1, Math.ceil(Math.hypot(dx, dy) / 10));
		for (let i = 1; i <= steps; i++) eraseAt([x + (dx * i) / steps, y + (dy * i) / steps]);
		lastPoint = point;
	}

	function pickAt(point: Point): BoardElement | null {
		const ctx = liveCanvas?.getContext('2d');
		if (!ctx) return null;
		const hit = elements.findLast((el) => hitTest(ctx, el, point[0], point[1]));
		if (hit) return hit;
		if (selected && contains(bounds(ctx, selected), point)) return selected;
		// Clicking the empty middle of a rectangle should pick it too.
		return (
			elements.findLast((el) => el.type === 'rect' && contains(bounds(ctx, el), point)) ?? null
		);
	}

	/** Updates the shape or move in progress to follow the pointer. */
	function dragTo(point: Point, shift: boolean) {
		lastPoint = point;
		if (moving) {
			const [x, y] = moving.from;
			const [dx, dy] = [point[0] - x, point[1] - y];
			// Ignore tiny movements, so a plain click only selects.
			if (!draft && Math.hypot(dx, dy) < 4) return;
			const ctx = liveCanvas!.getContext('2d')!;
			draft = translate(ctx, moving.original, dx, dy);
		} else if (draft && draft.type !== 'pen' && draft.type !== 'text') {
			const data = { ...draft.data, x2: point[0], y2: point[1] };
			draft = { ...draft, data: shift ? constrain(draft.type, data) : data };
		} else {
			return;
		}
		sendPreview(draft);
	}

	function handlePointerDown(event: PointerEvent) {
		if (!joined || activePointer !== null || event.button !== 0 || tool === 'text') return;
		activePointer = event.pointerId;
		liveCanvas!.setPointerCapture(event.pointerId);
		const point = toBoard(event);

		lastPoint = point;

		if (tool === 'select') {
			const hit = pickAt(point);
			selectedId = hit?.id ?? null;
			if (hit) moving = { original: hit, from: point };
		} else if (tool === 'eraser') {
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
		if (activePointer === null) {
			hovering = joined && tool === 'select' && pickAt(toBoard(event)) !== null;
			return;
		}
		if (event.pointerId !== activePointer) return;
		if (tool === 'eraser') {
			eraseTo(toBoard(event));
			return;
		}

		if (!moving && draft?.type === 'pen') {
			const coalesced = event.getCoalescedEvents?.() ?? [];
			for (const move of coalesced.length ? coalesced : [event]) {
				const point = toBoard(move);
				const points: Point[] = draft.data.points;
				const last = points[points.length - 1];
				if (Math.hypot(point[0] - last[0], point[1] - last[1]) < 2) continue;
				if (points.length >= MAX_POINTS) {
					finishDrawing(draft);
					draft = newPen([last, point]) as typeof draft;
				} else {
					points.push(point);
				}
			}
			draft = { ...draft };
			sendPreview(draft);
		} else {
			dragTo(toBoard(event), event.shiftKey);
		}
	}

	function finishDrawing(el: BoardElement) {
		record([{ kind: 'add', el }]);
		addElement(el);
	}

	function handlePointerUp(event: PointerEvent) {
		if (event.pointerId !== activePointer) return;
		const finished = draft;
		const original = moving?.original;
		cancelDraft();
		if (!finished || !joined) return;

		if (original) {
			record([{ kind: 'move', before: original, after: finished }]);
			moveElement(original, finished);
			return;
		}

		if (finished.type !== 'pen' && finished.type !== 'text') {
			const { x1, y1, x2, y2 } = finished.data;
			if (Math.hypot(x2 - x1, y2 - y1) < 4) {
				sendPreview(null);
				return;
			}
		}
		finishDrawing(finished);
	}

	function handlePointerCancel(event: PointerEvent) {
		if (event.pointerId === activePointer) abortPointer();
	}

	function abortPointer() {
		if (draft) sendPreview(null);
		cancelDraft();
	}

	function isTyping(event: KeyboardEvent): boolean {
		const target = event.target;
		return (
			target instanceof HTMLElement &&
			(target.isContentEditable || target.matches('input, textarea, select'))
		);
	}

	/** The pressed key in lower case, using the key's position on non-Latin layouts. */
	function keyName(event: KeyboardEvent): string {
		if (event.key.length === 1 && event.key > '\x7f' && event.code.startsWith('Key')) {
			return event.code.slice(3).toLowerCase();
		}
		return event.key.length === 1 ? event.key.toLowerCase() : event.key;
	}

	function handleShortcut(event: KeyboardEvent) {
		if (event.defaultPrevented || event.isComposing || isTyping(event)) return;
		const key = keyName(event);

		if (activePointer !== null) {
			if (key === 'Escape') abortPointer();
			else if (key === 'Shift') dragTo(lastPoint, true);
			return;
		}

		if (event.ctrlKey || event.metaKey) {
			if (event.altKey || (key !== 'z' && key !== 'y')) return;
			event.preventDefault();
			if (key === 'y' || event.shiftKey) redo();
			else undo();
			return;
		}
		if (event.altKey) return;

		if (key === 'Escape') {
			if (selectedId) selectedId = null;
			else fullscreen = false;
		} else if (key === 'f') {
			if (!event.repeat) fullscreen = !fullscreen;
		} else if (key === 'Delete' || key === 'Backspace') {
			if (!selected) return;
			event.preventDefault();
			deleteSelected();
		} else if (joined) {
			const match = TOOLS.find((item) => item.key === key);
			if (match) pickTool(match.id);
		}
	}

	function handleKeyUp(event: KeyboardEvent) {
		if (event.key === 'Shift' && activePointer !== null) dragTo(lastPoint, false);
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
			finishDrawing({
				id: crypto.randomUUID(),
				type: 'text',
				color,
				size,
				data: { x, y, text }
			});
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

	function paint(
		canvas: HTMLCanvasElement | null,
		width: number,
		items: BoardElement[],
		outlined: BoardElement | null = null
	) {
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
		if (outlined) drawSelection(ctx, outlined);
	}

	// Saved elements and in-progress strokes use separate canvases, so drawing
	// doesn't repaint the whole board on every pointer move.
	$effect(() => {
		const hidden = new Set(liveIds.split(' '));
		paint(
			baseCanvas,
			stageWidth,
			elements.filter((el) => !hidden.has(el.id))
		);
	});
	$effect(() => {
		const live = Object.values(previews);
		const outlined = selected && draft?.id === selected.id ? draft : selected;
		paint(liveCanvas, stageWidth, draft ? [...live, draft] : live, outlined);
	});

	// Stop the page behind the full-screen board from scrolling.
	$effect(() => {
		if (!fullscreen) return;
		document.documentElement.style.overflow = 'hidden';
		return () => (document.documentElement.style.overflow = '');
	});
</script>

<svelte:window onkeydown={handleShortcut} onkeyup={handleKeyUp} />

{#snippet icon(path: string)}
	<svg viewBox="0 0 20 20" width="18" height="18" aria-hidden="true"><path d={path} /></svg>
{/snippet}

<section class={['board', { fullscreen }]} aria-label="Whiteboard">
	<div class="toolbar">
		<div class="group" role="group" aria-label="Tool">
			{#each TOOLS as item (item.id)}
				<button
					type="button"
					class="tool"
					aria-label={item.label}
					aria-keyshortcuts={item.key.toUpperCase()}
					title="{item.label} ({item.key.toUpperCase()})"
					aria-pressed={tool === item.id}
					disabled={!joined}
					onclick={() => pickTool(item.id)}
				>
					{@render icon(item.icon)}
					<span class="key" aria-hidden="true">{item.key.toUpperCase()}</span>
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
					aria-label={item.label}
					title={item.label}
					aria-pressed={size === item.value}
					disabled={!joined}
					onclick={() => (size = item.value)}
				>
					<span class="dot" style:width="{item.value + 2}px" style:height="{item.value + 2}px"
					></span>
				</button>
			{/each}
		</div>

		<div class="group end">
			<button
				type="button"
				class="tool"
				aria-label="Undo"
				aria-keyshortcuts="Control+Z"
				title="Undo (Ctrl+Z)"
				disabled={!joined || undoStack.length === 0}
				onclick={undo}
			>
				{@render icon(ICONS.undo)}
			</button>
			<button
				type="button"
				class="tool"
				aria-label="Redo"
				aria-keyshortcuts="Control+Shift+Z"
				title="Redo (Ctrl+Shift+Z)"
				disabled={!joined || redoStack.length === 0}
				onclick={redo}
			>
				{@render icon(ICONS.redo)}
			</button>
			<button
				type="button"
				class="tool"
				aria-label="Clear"
				title="Clear the board for everyone"
				disabled={!joined || elements.length === 0}
				onclick={clearBoard}
			>
				{@render icon(ICONS.clear)}
			</button>
			<button
				type="button"
				class="tool"
				aria-label="Full screen"
				aria-keyshortcuts="F"
				aria-pressed={fullscreen}
				title={fullscreen ? 'Exit full screen (F or Esc)' : 'Full screen (F)'}
				onclick={() => (fullscreen = !fullscreen)}
			>
				{@render icon(fullscreen ? ICONS.collapse : ICONS.expand)}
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

	<div class="stage-area">
		<div
			class="stage"
			bind:clientWidth={stageWidth}
			style:aspect-ratio="{BOARD_WIDTH} / {BOARD_HEIGHT}"
		>
			<canvas bind:this={baseCanvas}></canvas>
			<canvas
				bind:this={liveCanvas}
				class={['live', joined ? tool : 'disabled', { hovering }]}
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
	</div>

	<p class="hint">{hint}</p>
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
		gap: 0.4rem 0.75rem;
		padding: 0.5rem 0.6rem;
		border-bottom: 1px solid #e8ebf3;
	}

	.group {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0.2rem;
	}

	.group.end {
		margin-left: auto;
	}

	.tool {
		position: relative;
		display: inline-flex;
		align-items: center;
		justify-content: center;
		width: 34px;
		height: 34px;
		padding: 0;
		border: 1px solid transparent;
		border-radius: 8px;
		background: #fff;
		color: #2a334d;
		font: inherit;
		cursor: pointer;
	}

	.tool svg {
		fill: none;
		stroke: currentColor;
		stroke-width: 1.6;
		stroke-linecap: round;
		stroke-linejoin: round;
	}

	.key {
		position: absolute;
		right: 3px;
		bottom: 1px;
		font-size: 0.58rem;
		font-weight: 600;
		line-height: 1.2;
		color: #6b7387;
	}

	.dot {
		border-radius: 50%;
		background: currentColor;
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

	.live.select {
		cursor: default;
	}

	.live.select.hovering {
		cursor: move;
	}

	.live.eraser {
		cursor:
			url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='20' height='20'%3E%3Ccircle cx='10' cy='10' r='7' fill='white' stroke='%231c2233' stroke-width='1.5'/%3E%3C/svg%3E")
				10 10,
			cell;
	}

	.live.disabled {
		cursor: not-allowed;
	}

	.hint {
		margin: 0;
		padding: 0.45rem 0.75rem;
		border-top: 1px solid #e8ebf3;
		background: #fafbff;
		font-size: 0.78rem;
		color: #6b7387;
	}

	.board.fullscreen {
		position: fixed;
		inset: 0;
		z-index: 100;
		display: flex;
		flex-direction: column;
		border: none;
		border-radius: 0;
	}

	/* Fit the fixed-ratio board inside whatever space is left. */
	.fullscreen .stage-area {
		flex: 1;
		min-height: 0;
		display: grid;
		place-items: center;
		background: #e8ebf3;
		container-type: size;
	}

	.fullscreen .stage {
		width: min(100cqw, 160cqh);
		background: #fff;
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
