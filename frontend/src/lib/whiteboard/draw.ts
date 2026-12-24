import {
	BOARD_HEIGHT,
	BOARD_WIDTH,
	type BoardElement,
	type Point,
	type ShapeData,
	type ShapeType
} from './types';

const FONT_FAMILY = 'ui-sans-serif, system-ui, sans-serif';
const LINE_HEIGHT = 1.25;

export function fontSize(size: number): number {
	return 16 + size * 3;
}

export function drawElement(ctx: CanvasRenderingContext2D, el: BoardElement) {
	ctx.save();
	ctx.strokeStyle = el.color;
	ctx.fillStyle = el.color;
	ctx.lineWidth = el.size;
	ctx.lineCap = 'round';
	ctx.lineJoin = 'round';

	switch (el.type) {
		case 'pen': {
			const { points } = el.data;
			if (points.length === 0) break;
			ctx.beginPath();
			ctx.moveTo(points[0][0], points[0][1]);
			// Curve through midpoints so fast strokes don't look angular.
			for (let i = 1; i < points.length - 1; i++) {
				const [x, y] = points[i];
				const [nx, ny] = points[i + 1];
				ctx.quadraticCurveTo(x, y, (x + nx) / 2, (y + ny) / 2);
			}
			const last = points[points.length - 1];
			ctx.lineTo(last[0], last[1]);
			ctx.stroke();
			break;
		}
		case 'line':
		case 'arrow': {
			const { x1, y1, x2, y2 } = el.data;
			ctx.beginPath();
			ctx.moveTo(x1, y1);
			ctx.lineTo(x2, y2);
			if (el.type === 'arrow') {
				const angle = Math.atan2(y2 - y1, x2 - x1);
				const head = Math.min(12 + el.size * 3, Math.hypot(x2 - x1, y2 - y1));
				for (const side of [-1, 1]) {
					const a = angle + (side * Math.PI) / 7;
					ctx.moveTo(x2, y2);
					ctx.lineTo(x2 - head * Math.cos(a), y2 - head * Math.sin(a));
				}
			}
			ctx.stroke();
			break;
		}
		case 'rect': {
			const { x1, y1, x2, y2 } = el.data;
			ctx.strokeRect(Math.min(x1, x2), Math.min(y1, y2), Math.abs(x2 - x1), Math.abs(y2 - y1));
			break;
		}
		case 'text': {
			ctx.font = `${fontSize(el.size)}px ${FONT_FAMILY}`;
			ctx.textBaseline = 'middle';
			ctx.fillText(el.data.text, el.data.x, el.data.y);
			break;
		}
	}
	ctx.restore();
}

function distanceToSegment(
	x: number,
	y: number,
	x1: number,
	y1: number,
	x2: number,
	y2: number
): number {
	const dx = x2 - x1;
	const dy = y2 - y1;
	const lengthSq = dx * dx + dy * dy;
	const t =
		lengthSq === 0 ? 0 : Math.max(0, Math.min(1, ((x - x1) * dx + (y - y1) * dy) / lengthSq));
	return Math.hypot(x - (x1 + t * dx), y - (y1 + t * dy));
}

/** Whether board point (x, y) touches the element. `ctx` is only used to measure text. */
export function hitTest(
	ctx: CanvasRenderingContext2D,
	el: BoardElement,
	x: number,
	y: number
): boolean {
	const reach = el.size / 2 + 10;

	switch (el.type) {
		case 'pen': {
			const { points } = el.data;
			if (points.length === 1) return Math.hypot(x - points[0][0], y - points[0][1]) <= reach;
			for (let i = 1; i < points.length; i++) {
				const [x1, y1] = points[i - 1];
				const [x2, y2] = points[i];
				if (distanceToSegment(x, y, x1, y1, x2, y2) <= reach) return true;
			}
			return false;
		}
		case 'line':
		case 'arrow': {
			const { x1, y1, x2, y2 } = el.data;
			return distanceToSegment(x, y, x1, y1, x2, y2) <= reach;
		}
		case 'rect': {
			const { x1, y1, x2, y2 } = el.data;
			return (
				distanceToSegment(x, y, x1, y1, x2, y1) <= reach ||
				distanceToSegment(x, y, x2, y1, x2, y2) <= reach ||
				distanceToSegment(x, y, x2, y2, x1, y2) <= reach ||
				distanceToSegment(x, y, x1, y2, x1, y1) <= reach
			);
		}
		case 'text':
			return contains(bounds(ctx, el), [x, y]);
	}
}

/** Outline of the element's shape, ignoring line thickness. `ctx` is only used to measure text. */
export function bounds(ctx: CanvasRenderingContext2D, el: BoardElement): ShapeData {
	switch (el.type) {
		case 'pen': {
			const box = { x1: Infinity, y1: Infinity, x2: -Infinity, y2: -Infinity };
			for (const [x, y] of el.data.points) {
				box.x1 = Math.min(box.x1, x);
				box.y1 = Math.min(box.y1, y);
				box.x2 = Math.max(box.x2, x);
				box.y2 = Math.max(box.y2, y);
			}
			return box;
		}
		case 'text': {
			ctx.save();
			ctx.font = `${fontSize(el.size)}px ${FONT_FAMILY}`;
			const width = ctx.measureText(el.data.text).width;
			ctx.restore();
			const half = (fontSize(el.size) * LINE_HEIGHT) / 2;
			const { x, y } = el.data;
			return { x1: x, y1: y - half, x2: x + width, y2: y + half };
		}
		default: {
			const { x1, y1, x2, y2 } = el.data;
			return {
				x1: Math.min(x1, x2),
				y1: Math.min(y1, y2),
				x2: Math.max(x1, x2),
				y2: Math.max(y1, y2)
			};
		}
	}
}

export function contains(box: ShapeData, [x, y]: Point): boolean {
	return x >= box.x1 && x <= box.x2 && y >= box.y1 && y <= box.y2;
}

export function drawSelection(ctx: CanvasRenderingContext2D, el: BoardElement) {
	const box = bounds(ctx, el);
	const pad = (el.type === 'text' ? 0 : el.size / 2) + 8;
	ctx.save();
	ctx.strokeStyle = '#4f5fe7';
	ctx.lineWidth = 2;
	ctx.setLineDash([8, 6]);
	ctx.strokeRect(
		box.x1 - pad,
		box.y1 - pad,
		box.x2 - box.x1 + pad * 2,
		box.y2 - box.y1 + pad * 2
	);
	ctx.restore();
}

/** Moves a copy of the element, stopping at the edges of the board. */
export function translate(
	ctx: CanvasRenderingContext2D,
	el: BoardElement,
	dx: number,
	dy: number
): BoardElement {
	const box = bounds(ctx, el);
	// The zeros keep an element that already hangs over an edge from jumping.
	const left = Math.min(0, Math.ceil(-box.x1));
	const right = Math.max(0, Math.floor(BOARD_WIDTH - box.x2));
	const up = Math.min(0, Math.ceil(-box.y1));
	const down = Math.max(0, Math.floor(BOARD_HEIGHT - box.y2));
	dx = Math.max(left, Math.min(right, dx));
	dy = Math.max(up, Math.min(down, dy));

	switch (el.type) {
		case 'pen':
			return {
				...el,
				data: { points: el.data.points.map(([x, y]): Point => [x + dx, y + dy]) }
			};
		case 'text':
			return { ...el, data: { ...el.data, x: el.data.x + dx, y: el.data.y + dy } };
		default: {
			const { x1, y1, x2, y2 } = el.data;
			return { ...el, data: { x1: x1 + dx, y1: y1 + dy, x2: x2 + dx, y2: y2 + dy } };
		}
	}
}

/** Shift while drawing: a square, or a line at a multiple of 45 degrees. */
export function constrain(type: ShapeType, { x1, y1, x2, y2 }: ShapeData): ShapeData {
	const width = Math.abs(x2 - x1);
	const height = Math.abs(y2 - y1);
	let ux = x2 < x1 ? -1 : 1;
	let uy = y2 < y1 ? -1 : 1;
	let length = Math.max(width, height);

	if (type !== 'rect') {
		const eighths = Math.round(Math.atan2(height, width) / (Math.PI / 4));
		if (eighths === 0) uy = 0;
		else if (eighths === 2) ux = 0;
		else length = Math.round((width + height) / 2);
	}

	if (ux) length = Math.min(length, ux > 0 ? BOARD_WIDTH - x1 : x1);
	if (uy) length = Math.min(length, uy > 0 ? BOARD_HEIGHT - y1 : y1);
	return { x1, y1, x2: x1 + ux * length, y2: y1 + uy * length };
}
