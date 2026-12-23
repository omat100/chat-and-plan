<script lang="ts">
	import { onMount } from 'svelte';
	import { api } from '../lib/api';

	type MeResponse = { user_id?: string; error?: unknown };

	let me = $state<string | null>(null);
	let checking = $state(true);
	let error = $state('');
	let notice = $state('');

	function messageOf(value: unknown, fallback: string): string {
		if (typeof value === 'string' && value) return value;
		if (value instanceof Error && value.message) return value.message;
		return fallback;
	}

	onMount(async () => {
		const token = localStorage.getItem('token');
		if (!token) {
			checking = false;
			return;
		}

		try {
			const data = await api.get<MeResponse>('/auth/me');
			if (data.error != null) throw new Error(messageOf(data.error, 'Something went wrong'));
			if (!data.user_id) throw new Error('Server did not return a user ID.');
			me = data.user_id;
		} catch (err) {
			error = messageOf(err, 'Could not reach the server.');
			if (error === 'Invalid token') localStorage.removeItem('token');
		} finally {
			checking = false;
		}
	});

	function logout() {
		localStorage.removeItem('token');
		me = null;
		error = '';
		notice = 'Signed out.';
	}
</script>

<svelte:head>
	<title>Chat</title>
</svelte:head>

<div class="page">
	<header class="hero">
		<span class="badge">Chat</span>
		<h1>Talk with your team, backed by your API.</h1>
		<p class="subtitle">
			Sign in to open or create a conversation, manage members, send messages, and search.
		</p>
	</header>

	<section class="card">
		{#if checking}
			<p class="muted">Checking your session…</p>
		{:else if me}
			<div class="signed-in">
				<div>
					<p class="label">Signed in</p>
					<p class="user-id"><code>{me}</code></p>
				</div>
				<div class="actions">
					<a class="btn primary" href="/chat">Open chat</a>
					<button type="button" class="btn ghost" onclick={logout}>Log out</button>
				</div>
			</div>
		{:else}
			{#if notice}
				<p class="notice">{notice}</p>
			{/if}
			{#if error}
				<p class="error">{error}</p>
			{/if}
			<p class="muted">You are not signed in.</p>
			<div class="actions">
				<a class="btn primary" href="/auth">Login / Register</a>
			</div>
		{/if}
	</section>
</div>

<style>
	:global(body) {
		margin: 0;
		background: #f4f6fb;
		color: #1c2233;
		font-family:
			ui-sans-serif,
			system-ui,
			-apple-system,
			'Segoe UI',
			Roboto,
			sans-serif;
	}

	* {
		box-sizing: border-box;
	}

	.page {
		min-height: 100vh;
		display: flex;
		flex-direction: column;
		align-items: center;
		justify-content: center;
		padding: 1.5rem;
		gap: 1.5rem;
	}

	.hero {
		max-width: 560px;
		text-align: center;
	}

	.badge {
		display: inline-block;
		font-size: 0.72rem;
		font-weight: 700;
		letter-spacing: 0.08em;
		text-transform: uppercase;
		color: #4f5fe7;
		background: #e7eafc;
		padding: 0.25rem 0.55rem;
		border-radius: 999px;
		margin-bottom: 0.75rem;
	}

	h1 {
		margin: 0 0 0.5rem;
		font-size: clamp(1.5rem, 3vw, 2rem);
		line-height: 1.2;
	}

	.subtitle {
		margin: 0;
		color: #5c657a;
		font-size: 0.95rem;
		line-height: 1.5;
	}

	.card {
		width: 100%;
		max-width: 460px;
		background: #fff;
		border: 1px solid #e1e5f0;
		border-radius: 16px;
		padding: 1.25rem;
		box-shadow: 0 10px 30px rgba(30, 41, 70, 0.07);
	}

	.signed-in {
		display: flex;
		flex-direction: column;
		gap: 1rem;
	}

	.label {
		margin: 0 0 0.25rem;
		font-size: 0.78rem;
		font-weight: 700;
		text-transform: uppercase;
		letter-spacing: 0.05em;
		color: #6b7387;
	}

	.user-id {
		margin: 0;
	}

	code {
		background: #eef0f8;
		padding: 0.15rem 0.4rem;
		border-radius: 5px;
		font-size: 0.82rem;
		word-break: break-all;
	}

	.muted {
		color: #6b7387;
		margin: 0 0 1rem;
		font-size: 0.92rem;
	}

	.error {
		color: #b42318;
		font-size: 0.88rem;
		margin: 0 0 0.75rem;
	}

	.notice {
		color: #1c6b3b;
		font-size: 0.88rem;
		margin: 0 0 0.75rem;
	}

	.actions {
		display: flex;
		gap: 0.6rem;
		flex-wrap: wrap;
	}

	.btn {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		border: 1px solid transparent;
		border-radius: 10px;
		padding: 0.62rem 1rem;
		font: inherit;
		font-size: 0.9rem;
		font-weight: 600;
		cursor: pointer;
		text-decoration: none;
		transition:
			background 0.15s,
			border-color 0.15s;
	}

	.btn.primary {
		background: #4f5fe7;
		color: #fff;
	}

	.btn.primary:hover {
		background: #3f4fd4;
	}

	.btn.ghost {
		background: #fff;
		border-color: #d4d9e6;
		color: #2a334d;
	}

	.btn.ghost:hover {
		background: #f2f4fa;
	}
</style>
