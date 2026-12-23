<script lang="ts">
	import { goto } from '$app/navigation';
	import { api } from '../../lib/api';

	type Mode = 'login' | 'register';

	let mode = $state<Mode>('login');
	let username = $state('');
	let email = $state('');
	let password = $state('');
	let error = $state('');
	let message = $state('');
	let loading = $state(false);

	function switchMode(next: Mode) {
		mode = next;
		error = '';
		message = '';
	}

	async function handleSubmit(event: SubmitEvent) {
		event.preventDefault();
		error = '';
		message = '';
		loading = true;

		try {
			if (mode === 'login') {
				const data = await api.post<{ token: string }>('/auth/login', {
					email,
					password
				});
				localStorage.setItem('token', data.token);
				message = 'Logged in successfully.';
				password = '';
				await goto('/chat');
			} else {
				await api.post('/auth/register', {
					username,
					email,
					password
				});
				mode = 'login';
				username = '';
				password = '';
				message = 'Account created. Please log in.';
			}
		} catch (err) {
			error = err instanceof Error ? err.message : 'Something went wrong';
		} finally {
			loading = false;
		}
	}
</script>

<div class="auth">
	<p class="back"><a href="/">← Back to home</a></p>
	<div class="tabs">
		<button
			type="button"
			class={mode === 'login' ? 'active' : ''}
			onclick={() => switchMode('login')}
		>
			Login
		</button>
		<button
			type="button"
			class={mode === 'register' ? 'active' : ''}
			onclick={() => switchMode('register')}
		>
			Register
		</button>
	</div>

	<form onsubmit={handleSubmit}>
		{#if mode === 'register'}
			<label>
				Username
				<input type="text" bind:value={username} required autocomplete="username" />
			</label>
		{/if}

		<label>
			Email
			<input type="email" bind:value={email} required autocomplete="email" />
		</label>

		<label>
			Password
			<input
				type="password"
				bind:value={password}
				required
				autocomplete={mode === 'login' ? 'current-password' : 'new-password'}
			/>
		</label>

		{#if error}
			<p class="error">{error}</p>
		{/if}

		{#if message}
			<p class="message">{message}</p>
		{/if}

		<button type="submit" disabled={loading}>
			{loading ? 'Please wait...' : mode === 'login' ? 'Login' : 'Register'}
		</button>
	</form>
</div>

<style>
	.auth {
		max-width: 320px;
		margin: 4rem auto;
		padding: 1.5rem;
		border: 1px solid #ccc;
		border-radius: 8px;
		font-family: sans-serif;
	}

	.back {
		margin: 0 0 1rem;
		font-size: 0.85rem;
	}

	.back a {
		color: #555;
		text-decoration: none;
	}

	.back a:hover {
		text-decoration: underline;
	}

	.tabs {
		display: flex;
		gap: 0.5rem;
		margin-bottom: 1rem;
	}

	.tabs button {
		flex: 1;
		padding: 0.5rem;
		border: 1px solid #ccc;
		border-radius: 4px;
		background: #f5f5f5;
		cursor: pointer;
	}

	.tabs button.active {
		background: #333;
		color: #fff;
	}

	form {
		display: flex;
		flex-direction: column;
		gap: 0.75rem;
	}

	label {
		display: flex;
		flex-direction: column;
		gap: 0.25rem;
		font-size: 0.9rem;
	}

	input {
		padding: 0.5rem;
		border: 1px solid #ccc;
		border-radius: 4px;
	}

	button[type='submit'] {
		padding: 0.5rem;
		border: none;
		border-radius: 4px;
		background: #333;
		color: #fff;
		cursor: pointer;
	}

	button[type='submit']:disabled {
		opacity: 0.6;
		cursor: default;
	}

	.error {
		margin: 0;
		color: #c00;
		font-size: 0.9rem;
	}

	.message {
		margin: 0;
		color: #080;
		font-size: 0.9rem;
	}
</style>
