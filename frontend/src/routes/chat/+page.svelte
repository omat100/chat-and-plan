<script lang="ts">
	import { onDestroy, onMount, tick } from 'svelte';
	import { goto } from '$app/navigation';
	import { Socket, type Channel } from 'phoenix';
	import { api } from '../../lib/api';
	import Whiteboard from '../../lib/whiteboard/Whiteboard.svelte';

	type Member = { user_id: string; username: string };
	type ChatSummary = { conversation_id: string; group_name: string | null; members: Member[] };
	type UserResult = { user_id: string; username: string; email: string };
	type Message = {
		message_id: string;
		message: string;
		convo_id: string;
		sender_id: string;
		time: string | null;
		inserted_at?: string;
		updated_at?: string;
	};
	type ApiError = { error?: unknown };

	let me = $state<string | null>(null);
	let authChecked = $state(false);
	let authNotice = $state('');

	let convoId = $state('');
	let chats = $state<ChatSummary[]>([]);
	let chatsLoading = $state(false);
	let chatsError = $state('');
	let groupName = $state('');
	let members = $state<Member[]>([]);
	let messages = $state<Message[]>([]);
	let loadingChat = $state(false);
	let creating = $state(false);
	let sending = $state(false);
	let addingUsername = $state<string | null>(null);
	let searchingUsers = $state(false);
	let searchingMessages = $state(false);

	let newGroupName = $state('');
	let messageText = $state('');
	let searchUsername = $state('');
	let userResults = $state<UserResult[]>([]);
	let searchQuery = $state('');
	let messageSearchResults = $state<Message[] | null>(null);

	let convoError = $state('');
	let actionError = $state('');
	let notice = $state('');

	let threadEl = $state<HTMLDivElement | null>(null);
	let pollTimer: ReturnType<typeof setInterval> | null = null;
	let lastMessageId: string | null = null;
	let refreshing = false;
	let refreshAgain = false;

	let socket = $state.raw<Socket | null>(null);
	let channel: Channel | null = null;
	let joinedConvoId: string | null = null;
	let socketStatus = $state<'connecting' | 'live' | 'offline'>('connecting');
	let channelJoined = $state(false);
	let boardOpen = $state(false);

	let typingUsers = $state<Record<string, string>>({});
	const typingTimers = new Map<string, ReturnType<typeof setTimeout>>();
	let localTypingTimer: ReturnType<typeof setTimeout> | null = null;
	let localTypingSentAt = 0;
	let localTypingActive = false;

	let typingLabel = $derived.by(() => {
		const names = Object.values(typingUsers);
		if (names.length === 0) return '';
		if (names.length === 1) return `${names[0]} is typing…`;
		if (names.length === 2) return `${names[0]} and ${names[1]} are typing…`;
		return 'Several people are typing…';
	});
	let realtimeLabel = $derived(
		!socket || socketStatus === 'offline'
			? 'offline — polling fallback'
			: socketStatus === 'live' && (!convoId || channelJoined)
				? 'connected'
				: 'connecting…'
	);
	let orderedMessages = $derived([...messages].reverse());
	let namesById = $derived(new Map(members.map((member) => [member.user_id, member.username])));

	function errorMessage(err: unknown): string {
		if (err instanceof Error && err.message) return err.message;
		if (typeof err === 'string') return err;
		return 'Something went wrong';
	}

	function assertOk<T extends object>(data: T): T {
		if ('error' in data && (data as ApiError).error != null) {
			throw new Error(errorMessage((data as ApiError).error));
		}
		return data;
	}

	function senderName(userId: string): string {
		return namesById.get(userId) ?? userId;
	}

	function isMember(userId: string): boolean {
		return members.some((member) => member.user_id === userId);
	}

	function chatMembers(chat: ChatSummary): string {
		return chat.members.map((member) => member.username).join(', ');
	}

	function formatTime(value: string | null | undefined): string {
		if (!value) return '';
		const date = new Date(value);
		if (Number.isNaN(date.getTime())) return value;
		return date.toLocaleString();
	}

	function scrollToBottom() {
		if (threadEl) threadEl.scrollTop = threadEl.scrollHeight;
	}

	function stopPolling() {
		if (pollTimer !== null) {
			clearInterval(pollTimer);
			pollTimer = null;
		}
	}

	function startPolling() {
		stopPolling();
		pollTimer = setInterval(() => {
			if (!document.hidden) void refreshMessages();
		}, 1000);
	}

	function syncUrl(id: string | null) {
		const url = new URL(window.location.href);
		if (id) url.searchParams.set('convo_id', id);
		else url.searchParams.delete('convo_id');
		window.history.replaceState(null, '', url);
	}

	function resumePolling() {
		if (convoId && pollTimer === null) startPolling();
	}

	function removeTypingUser(userId: string) {
		const timer = typingTimers.get(userId);
		if (timer !== undefined) {
			clearTimeout(timer);
			typingTimers.delete(userId);
		}
		if (userId in typingUsers) {
			const next = { ...typingUsers };
			delete next[userId];
			typingUsers = next;
		}
	}

	function clearTypingUsers() {
		for (const timer of typingTimers.values()) clearTimeout(timer);
		typingTimers.clear();
		typingUsers = {};
	}

	function setTypingUser(userId: string, username: string, isTyping: boolean) {
		removeTypingUser(userId);
		if (!isTyping) return;
		typingUsers = { ...typingUsers, [userId]: username };
		typingTimers.set(
			userId,
			setTimeout(() => removeTypingUser(userId), 4000)
		);
	}

	function pushTyping(isTyping: boolean): boolean {
		const activeChannel = channel;
		if (!activeChannel || !channelJoined || !socket?.isConnected()) return false;
		activeChannel.push('typing', { is_typing: isTyping }, 1000);
		return true;
	}

	function stopLocalTyping(notify = true) {
		if (localTypingTimer !== null) {
			clearTimeout(localTypingTimer);
			localTypingTimer = null;
		}
		if (localTypingActive) {
			localTypingActive = false;
			if (notify) pushTyping(false);
		}
	}

	function handleTypingInput(event: Event) {
		const value =
			(event.currentTarget as HTMLInputElement | null)?.value ?? messageText;
		if (!value.trim()) {
			stopLocalTyping();
			return;
		}

		const now = Date.now();
		if (!localTypingActive || now - localTypingSentAt > 1500) {
			if (pushTyping(true)) {
				localTypingActive = true;
				localTypingSentAt = now;
			}
		}

		if (localTypingActive) {
			if (localTypingTimer !== null) clearTimeout(localTypingTimer);
			localTypingTimer = setTimeout(() => {
				localTypingTimer = null;
				if (localTypingActive) {
					localTypingActive = false;
					pushTyping(false);
				}
			}, 1500);
		}
	}

	function closeChannel() {
		stopLocalTyping();
		clearTypingUsers();
		const activeChannel = channel;
		channel = null;
		joinedConvoId = null;
		channelJoined = false;
		if (activeChannel) activeChannel.leave();
	}

	function addMessage(incoming: Message) {
		if (!incoming?.message_id) return;
		if (!messages.some((msg) => msg.message_id === incoming.message_id)) {
			messages = [incoming, ...messages];
		}
		const newest = messages.length ? messages[0].message_id : null;
		if (newest !== lastMessageId) {
			lastMessageId = newest;
			void tick().then(scrollToBottom);
		}
	}

	function joinChannel(id: string) {
		if (!socket || !socket.isConnected()) return;
		if (channel && joinedConvoId === id) return;
		closeChannel();

		const nextChannel = socket.channel(`chat:${id}`, {});
		channel = nextChannel;
		joinedConvoId = id;

		nextChannel.on('message_received', (payload: Message) => {
			if (convoId === id) {
				removeTypingUser(payload.sender_id);
				addMessage(payload);
			}
		});

		nextChannel.on(
			'user_typing',
			(payload: { user_id?: string; username?: string; is_typing?: boolean }) => {
				if (convoId !== id || !payload?.user_id || payload.user_id === me) return;
				if (typeof payload.is_typing !== 'boolean') return;
				setTypingUser(
					payload.user_id,
					payload.username || senderName(payload.user_id),
					payload.is_typing
				);
			}
		);

		nextChannel
			.join()
			.receive('ok', (resp: { messages?: Message[] } | undefined) => {
				if (channel !== nextChannel) return;
				channelJoined = true;
				if (convoId !== id) return;
				const next = resp?.messages ?? [];
				messages = next;
				lastMessageId = next.length ? next[0].message_id : null;
				convoError = '';
				stopPolling();
				void tick().then(scrollToBottom);
			})
			.receive('error', (resp: { reason?: unknown } | undefined) => {
				if (channel !== nextChannel) return;
				channel = null;
				joinedConvoId = null;
				channelJoined = false;
				nextChannel.leave();
				if (convoId === id) {
					convoError = errorMessage(resp?.reason ?? 'Could not join chat channel.');
					resumePolling();
				}
			})
			.receive('timeout', () => {
				if (channel !== nextChannel) return;
				channelJoined = false;
				if (convoId === id) resumePolling();
			});
	}

	function connectSocket(token: string) {
		disconnectSocket();
		socketStatus = 'connecting';
		const nextSocket = new Socket('ws://localhost:4000/socket', { params: { token } });
		socket = nextSocket;

		nextSocket.onOpen(() => {
			if (socket !== nextSocket) return;
			socketStatus = 'live';
			if (convoId) joinChannel(convoId);
		});
		nextSocket.onClose(() => {
			if (socket !== nextSocket) return;
			socketStatus = 'offline';
			channelJoined = false;
			stopLocalTyping(false);
			clearTypingUsers();
			resumePolling();
		});
		nextSocket.onError(() => {
			if (socket !== nextSocket) return;
			socketStatus = 'offline';
			channelJoined = false;
			stopLocalTyping(false);
			clearTypingUsers();
			resumePolling();
		});
		nextSocket.connect();
	}

	function disconnectSocket() {
		closeChannel();
		const current = socket;
		socket = null;
		if (current) current.disconnect();
		socketStatus = 'connecting';
	}

	async function loadChats() {
		chatsLoading = true;
		chatsError = '';
		try {
			const data = assertOk(await api.get<{ chats?: ChatSummary[] } & ApiError>('/chat/all'));
			chats = data.chats ?? [];
		} catch (err) {
			chatsError = errorMessage(err);
		} finally {
			chatsLoading = false;
		}
	}

	function openChat(id: string) {
		if (id !== convoId && !loadingChat) void openConversation(id);
	}

	async function refreshMessages() {
		const id = convoId;
		if (!id) return;
		if (refreshing) {
			refreshAgain = true;
			return;
		}
		refreshing = true;

		try {
			const data = assertOk(
				await api.get<{ messages?: Message[] } & ApiError>(
					`/chat/${encodeURIComponent(id)}`
				)
			);
			if (id !== convoId) return;

			const next = data.messages ?? [];
			const newest = next.length ? next[0].message_id : null;
			messages = next;
			convoError = '';

			if (newest !== lastMessageId) {
				lastMessageId = newest;
				await tick();
				scrollToBottom();
			}
		} catch (err) {
			if (id === convoId) convoError = errorMessage(err);
		} finally {
			refreshing = false;
			if (refreshAgain) {
				refreshAgain = false;
				void refreshMessages();
			}
		}
	}

	async function loadMembers(id: string) {
		const info = assertOk(
			await api.get<
				{ group_name?: string | null; members?: Member[] } & ApiError
			>(`/chat/${encodeURIComponent(id)}/members`)
		);
		groupName = info.group_name ?? '';
		members = info.members ?? [];
	}

	async function openConversation(rawId: string) {
		const id = rawId.trim();
		if (!id) return;

		convoError = '';
		actionError = '';
		notice = '';
		loadingChat = true;

		try {
			const [chatData, info] = await Promise.all([
				api.get<{ messages?: Message[] } & ApiError>(`/chat/${encodeURIComponent(id)}`),
				api.get<{ group_name?: string | null; members?: Member[] } & ApiError>(
					`/chat/${encodeURIComponent(id)}/members`
				)
			]);
			assertOk(chatData);
			assertOk(info);

			closeChannel();
			stopPolling();
			convoId = id;
			groupName = info.group_name ?? '';
			members = info.members ?? [];
			messageSearchResults = null;
			searchQuery = '';
			userResults = [];
			searchUsername = '';

			const next = chatData.messages ?? [];
			lastMessageId = next.length ? next[0].message_id : null;
			messages = next;
			syncUrl(id);
			startPolling();
			joinChannel(id);

			await tick();
			scrollToBottom();
		} catch (err) {
			convoError = errorMessage(err);
		} finally {
			loadingChat = false;
		}
	}

	async function handleCreate(event: SubmitEvent) {
		event.preventDefault();
		const name = newGroupName.trim();
		if (!name || creating) return;

		creating = true;
		convoError = '';
		actionError = '';
		notice = '';

		try {
			const data = assertOk(
				await api.post<{ ok?: unknown } & ApiError>('/chat/create', {
					group_name: name
				})
			);
			if (typeof data.ok !== 'string' || !data.ok) {
				throw new Error('Server did not return a conversation ID.');
			}

			const id = data.ok;
			newGroupName = '';
			await openConversation(id);
			void loadChats();
			if (convoId === id) notice = 'Conversation created.';
		} catch (err) {
			actionError = errorMessage(err);
		} finally {
			creating = false;
		}
	}

	async function handleSend(event: SubmitEvent) {
		event.preventDefault();
		const text = messageText.trim();
		if (!text || sending || !convoId) return;

		sending = true;
		actionError = '';
		notice = '';
		stopLocalTyping();

		try {
			const activeChannel = channel;
			if (activeChannel && channelJoined && socket?.isConnected()) {
				await new Promise<void>((resolve, reject) => {
					activeChannel
						.push('new_message', { message: text })
						.receive('ok', () => resolve())
						.receive('error', (resp: { reason?: unknown } | undefined) =>
							reject(new Error(errorMessage(resp?.reason ?? 'Could not send message.')))
						)
						.receive('timeout', () => reject(new Error('Sending timed out.')));
				});
				messageText = '';
			} else {
				const data = assertOk(
					await api.post<{ ok?: string } & ApiError>(
						`/chat/${encodeURIComponent(convoId)}`,
						{ message: text }
					)
				);
				if (!data.ok) throw new Error('Server did not confirm the message.');
				messageText = '';
				await refreshMessages();
			}
		} catch (err) {
			actionError = errorMessage(err);
		} finally {
			sending = false;
		}
	}

	async function handleSearchUsers(event: SubmitEvent) {
		event.preventDefault();
		const name = searchUsername.trim();
		if (!name || searchingUsers) return;

		searchingUsers = true;
		actionError = '';
		notice = '';

		try {
			const data = assertOk(
				await api.get<{ users?: UserResult[] } & ApiError>(
					`/chat/search/${encodeURIComponent(name)}`
				)
			);
			userResults = data.users ?? [];
		} catch (err) {
			userResults = [];
			actionError = errorMessage(err);
		} finally {
			searchingUsers = false;
		}
	}

	async function addMember(username: string) {
		if (!convoId || addingUsername !== null) return;

		addingUsername = username;
		actionError = '';
		notice = '';

		try {
			const data = assertOk(
				await api.post<{ ok?: string } & ApiError>(
					`/chat/${encodeURIComponent(convoId)}/add`,
					{ username_to_add: username }
				)
			);
			if (!data.ok) throw new Error('Server did not confirm the member.');
			await loadMembers(convoId);
			void loadChats();
			notice = `Added ${username}.`;
		} catch (err) {
			actionError = errorMessage(err);
		} finally {
			addingUsername = null;
		}
	}

	async function handleSearchMessages(event: SubmitEvent) {
		event.preventDefault();
		const text = searchQuery.trim();
		if (!convoId || !text || searchingMessages) return;

		searchingMessages = true;
		actionError = '';
		notice = '';

		try {
			const data = assertOk(
				await api.get<{ search?: Message[] } & ApiError>(
					`/chat/${encodeURIComponent(convoId)}/search/${encodeURIComponent(text)}`
				)
			);
			messageSearchResults = data.search ?? [];
		} catch (err) {
			messageSearchResults = null;
			actionError = errorMessage(err);
		} finally {
			searchingMessages = false;
		}
	}

	function clearMessageSearch() {
		searchQuery = '';
		messageSearchResults = null;
	}

	function leaveConversation() {
		stopPolling();
		closeChannel();
		convoId = '';
		groupName = '';
		members = [];
		messages = [];
		userResults = [];
		messageSearchResults = null;
		searchUsername = '';
		searchQuery = '';
		convoError = '';
		actionError = '';
		notice = '';
		lastMessageId = null;
		syncUrl(null);
		void loadChats();
	}

	function logout() {
		stopPolling();
		disconnectSocket();
		localStorage.removeItem('token');
		void goto('/auth');
	}

	onMount(async () => {
		const token = localStorage.getItem('token');
		if (!token) {
			authChecked = true;
			return;
		}

		try {
			const data = assertOk(await api.get<{ user_id?: string } & ApiError>('/auth/me'));
			if (!data.user_id) throw new Error('Server did not return a user ID.');
			me = data.user_id;
			authChecked = true;
			connectSocket(token);
			void loadChats();

			const params = new URLSearchParams(window.location.search);
			const initial = params.get('convo_id');
			if (initial) {
				await openConversation(initial);
			}
		} catch (err) {
			const message = errorMessage(err);
			if (message === 'Invalid token') localStorage.removeItem('token');
			authNotice = message;
			authChecked = true;
		}
	});

	onDestroy(() => {
		stopPolling();
		disconnectSocket();
	});
</script>

<svelte:head>
	<title>Chat</title>
</svelte:head>

{#if !authChecked}
	<div class="screen center">
		<p class="muted">Checking session…</p>
	</div>
{:else if !me}
	<div class="screen center">
		<div class="card narrow">
			<h1>Chat</h1>
			{#if authNotice}
				<p class="error">{authNotice}</p>
			{:else}
				<p class="muted">Sign in to use chat.</p>
			{/if}
			<a class="btn primary" href="/auth">Go to login</a>
			<a class="link" href="/">Back to home</a>
		</div>
	</div>
{:else}
	<div class={['screen', { wide: boardOpen && convoId }]}>
		<header class="topbar">
			<div>
				<h1>Chat</h1>
				<p class="muted small">
					Your user ID: <code>{me}</code> · Realtime {realtimeLabel}
				</p>
			</div>
			<div class="topbar-actions">
				<a class="btn ghost" href="/">Home</a>
				<button type="button" class="btn ghost" onclick={logout}>Log out</button>
			</div>
		</header>

		{#if convoError}
			<p class="banner error">{convoError}</p>
		{/if}
		{#if actionError}
			<p class="banner error">{actionError}</p>
		{/if}
		{#if notice}
			<p class="banner success">{notice}</p>
		{/if}

		{#if !convoId}
			<div class="setup">
				<section class="card chats-card">
					<div class="section-head">
						<div>
							<h2>Your conversations</h2>
							<p class="muted small">Conversations you are a member of.</p>
						</div>
						<button
							type="button"
							class="btn ghost small-btn"
							onclick={() => void loadChats()}
							disabled={chatsLoading}
						>
							{chatsLoading ? 'Loading…' : 'Refresh'}
						</button>
					</div>

					{#if chatsError}
						<p class="error">{chatsError}</p>
						<button
							type="button"
							class="btn ghost small-btn"
							onclick={() => void loadChats()}
							disabled={chatsLoading}
						>
							Retry
						</button>
					{:else if chatsLoading && chats.length === 0}
						<p class="muted small">Loading conversations…</p>
					{:else if chats.length === 0}
						<p class="muted small">No conversations yet — create one below.</p>
					{:else}
						<ul class="chat-list">
							{#each chats as chat (chat.conversation_id)}
								<li>
									<button
										type="button"
										class="chat-item"
										onclick={() => openChat(chat.conversation_id)}
										disabled={loadingChat}
									>
										<span class="chat-name">{chat.group_name || 'Unnamed group'}</span>
										<span class="muted small chat-meta">
											{chat.members.length}
											{chat.members.length === 1 ? 'member' : 'members'}
											{#if chat.members.length > 0}
												· {chatMembers(chat)}
											{/if}
										</span>
									</button>
								</li>
							{/each}
						</ul>
					{/if}
				</section>

				<form class="card" onsubmit={handleCreate}>
					<h2>Create conversation</h2>
					<p class="muted small">Creates a new group and adds you as the first member.</p>
					<label>
						Group name
						<input
							type="text"
							bind:value={newGroupName}
							placeholder="Group name"
							required
							disabled={creating}
						/>
					</label>
					<button type="submit" class="btn primary" disabled={creating}>
						{creating ? 'Creating…' : 'Create conversation'}
					</button>
				</form>
			</div>
		{:else}
			<div class={['layout', { 'with-board': boardOpen }]}>
				<aside class="sidebar">
					<section class="card room">
						<div class="room-head">
							<div>
								<h2>{groupName || 'Unnamed group'}</h2>
								<p class="muted small id-line">{convoId}</p>
							</div>
							<button type="button" class="btn ghost small-btn" onclick={leaveConversation}>
								All chats
							</button>
						</div>

						<h3>Members ({members.length})</h3>
						{#if members.length === 0}
							<p class="muted small">No members found.</p>
						{:else}
							<ul class="members">
								{#each members as member (member.user_id)}
									<li>
										<span class="avatar">{member.username.slice(0, 1).toUpperCase()}</span>
										<span class="member-name">{member.username}</span>
										{#if member.user_id === me}
											<span class="tag">You</span>
										{/if}
									</li>
								{/each}
							</ul>
						{/if}
					</section>

					<section class="card">
						<div class="section-head">
							<h3>Your conversations</h3>
							<button
								type="button"
								class="link-btn"
								onclick={() => void loadChats()}
								disabled={chatsLoading}
							>
								{chatsLoading ? '…' : 'Refresh'}
							</button>
						</div>

						{#if chatsError}
							<p class="error small">{chatsError}</p>
						{:else if chatsLoading && chats.length === 0}
							<p class="muted small">Loading…</p>
						{:else if chats.length === 0}
							<p class="muted small">No conversations found.</p>
						{:else}
							<ul class="chat-list compact">
								{#each chats as chat (chat.conversation_id)}
									<li>
										<button
											type="button"
											class={chat.conversation_id === convoId ? 'chat-item active' : 'chat-item'}
											onclick={() => openChat(chat.conversation_id)}
											disabled={loadingChat}
										>
											<span class="chat-name">{chat.group_name || 'Unnamed group'}</span>
											<span class="muted small chat-meta">
												{chat.members.length}
												{chat.members.length === 1 ? 'member' : 'members'}
											</span>
										</button>
									</li>
								{/each}
							</ul>
						{/if}
					</section>

					<section class="card">
						<h3>Add member</h3>
						<form class="inline-form" onsubmit={handleSearchUsers}>
							<input
								type="text"
								bind:value={searchUsername}
								placeholder="Search username"
								aria-label="Search username"
								required
								disabled={searchingUsers}
							/>
							<button type="submit" class="btn primary small-btn" disabled={searchingUsers}>
								{searchingUsers ? '…' : 'Find'}
							</button>
						</form>

						{#if userResults.length > 0}
							<ul class="users">
								{#each userResults as user (user.user_id)}
									<li>
										<div class="user-info">
											<span class="member-name">{user.username}</span>
											<span class="muted small">{user.email}</span>
										</div>
										<button
											type="button"
											class="btn small-btn"
											disabled={addingUsername !== null || isMember(user.user_id)}
											onclick={() => addMember(user.username)}
										>
											{#if addingUsername === user.username}
												Adding…
											{:else if isMember(user.user_id)}
												Member
											{:else}
												Add
											{/if}
										</button>
									</li>
								{/each}
							</ul>
						{/if}
					</section>

					<section class="card">
						<h3>Search messages</h3>
						<form class="inline-form" onsubmit={handleSearchMessages}>
							<input
								type="text"
								bind:value={searchQuery}
								placeholder="Search in this chat"
								aria-label="Search messages"
								required
								disabled={searchingMessages}
							/>
							<button type="submit" class="btn primary small-btn" disabled={searchingMessages}>
								{searchingMessages ? '…' : 'Search'}
							</button>
						</form>

						{#if messageSearchResults !== null}
							<div class="search-results">
								<div class="results-head">
									<span class="muted small">
										{messageSearchResults.length}
										{messageSearchResults.length === 1 ? 'match' : 'matches'}
									</span>
									<button type="button" class="link-btn" onclick={clearMessageSearch}>
										Clear
									</button>
								</div>
								{#if messageSearchResults.length === 0}
									<p class="muted small">No matching messages.</p>
								{:else}
									<ul class="result-list">
										{#each messageSearchResults as msg (msg.message_id)}
											<li>
												<p>{msg.message}</p>
												<span class="muted small">
													{senderName(msg.sender_id)} · {formatTime(msg.time ?? msg.inserted_at)}
												</span>
											</li>
										{/each}
									</ul>
								{/if}
							</div>
						{/if}
					</section>
				</aside>

				{#if boardOpen && socket}
					<div class="board-slot">
						{#key convoId}
							<Whiteboard {socket} {convoId} {me} />
						{/key}
					</div>
				{/if}

				<section class="chat-panel card">
					<div class="chat-head">
						<button
							type="button"
							class="btn ghost small-btn"
							aria-pressed={boardOpen}
							onclick={() => (boardOpen = !boardOpen)}
						>
							{boardOpen ? 'Hide whiteboard' : 'Whiteboard'}
						</button>
					</div>
					<div class="messages" bind:this={threadEl}>
						{#if orderedMessages.length === 0}
							<p class="empty muted">No messages yet.</p>
						{:else}
							{#each orderedMessages as msg (msg.message_id)}
								<div class={msg.sender_id === me ? 'message own' : 'message'}>
									<div class="meta">
										<span class="sender">{senderName(msg.sender_id)}</span>
										<span class="time">{formatTime(msg.time ?? msg.inserted_at)}</span>
									</div>
									<p class="text">{msg.message}</p>
								</div>
							{/each}
						{/if}
					</div>

					<div class="chat-footer">
						{#if typingLabel}
							<p class="typing-indicator muted small">{typingLabel}</p>
						{/if}

						<form class="composer" onsubmit={handleSend}>
							<input
								type="text"
								bind:value={messageText}
								oninput={handleTypingInput}
								onblur={() => stopLocalTyping()}
								placeholder="Type a message"
								aria-label="Message"
								autocomplete="off"
								disabled={sending}
							/>
							<button type="submit" class="btn primary" disabled={sending || !messageText.trim()}>
								{sending ? 'Sending…' : 'Send'}
							</button>
						</form>
					</div>
				</section>
			</div>
		{/if}
	</div>
{/if}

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

	.screen {
		min-height: 100vh;
		padding: 1.5rem;
		max-width: 1280px;
		margin: 0 auto;
	}

	.screen.wide {
		max-width: 1900px;
	}

	.screen.center {
		display: flex;
		align-items: center;
		justify-content: center;
	}

	h1,
	h2,
	h3 {
		margin: 0;
		line-height: 1.25;
	}

	h1 {
		font-size: 1.4rem;
	}

	h2 {
		font-size: 1.1rem;
	}

	h3 {
		font-size: 0.85rem;
		text-transform: uppercase;
		letter-spacing: 0.05em;
		color: #6b7387;
		margin-bottom: 0.55rem;
	}

	.muted {
		color: #6b7387;
	}

	.small {
		font-size: 0.82rem;
	}

	code {
		background: #e8ebf4;
		padding: 0.1rem 0.35rem;
		border-radius: 4px;
		font-size: 0.8em;
		word-break: break-all;
	}

	.topbar {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: 1rem;
		margin-bottom: 1rem;
		flex-wrap: wrap;
	}

	.topbar p {
		margin: 0.15rem 0 0;
	}

	.topbar-actions {
		display: flex;
		gap: 0.5rem;
	}

	.card {
		background: #ffffff;
		border: 1px solid #e1e5f0;
		border-radius: 14px;
		padding: 1rem;
		box-shadow: 0 8px 24px rgba(30, 41, 70, 0.05);
	}

	.card.narrow {
		max-width: 360px;
		width: 100%;
		display: flex;
		flex-direction: column;
		gap: 0.85rem;
		text-align: center;
	}

	.setup {
		display: flex;
		flex-direction: column;
		gap: 1rem;
		max-width: 760px;
		margin: 2rem auto 0;
	}

	.chats-card {
		display: flex;
		flex-direction: column;
		gap: 0.75rem;
	}

	.section-head {
		display: flex;
		align-items: flex-start;
		justify-content: space-between;
		gap: 0.75rem;
		margin-bottom: 0.75rem;
	}

	.section-head h3 {
		margin-bottom: 0;
	}

	.chat-list {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
	}

	.chat-list.compact {
		max-height: 260px;
		overflow-y: auto;
		gap: 0.35rem;
	}

	.chat-item {
		width: 100%;
		text-align: left;
		border: 1px solid #e1e5f0;
		border-radius: 10px;
		background: #fff;
		padding: 0.6rem 0.7rem;
		font: inherit;
		color: inherit;
		cursor: pointer;
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
		transition:
			border-color 0.15s,
			background 0.15s;
	}

	.chat-item:hover:not(:disabled) {
		border-color: #b9c2f3;
		background: #f7f8ff;
	}

	.chat-item.active {
		border-color: #4f5fe7;
		background: #eef1ff;
	}

	.chat-item:disabled {
		opacity: 0.6;
		cursor: default;
	}

	.chat-name {
		font-weight: 700;
		font-size: 0.9rem;
		overflow-wrap: anywhere;
	}

	.chat-meta {
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}

	.chat-list.compact .chat-meta {
		display: block;
		font-size: 0.75rem;
	}

	form label {
		display: flex;
		flex-direction: column;
		gap: 0.3rem;
		font-size: 0.85rem;
		font-weight: 600;
		margin: 0.75rem 0;
	}

	input {
		width: 100%;
		padding: 0.6rem 0.7rem;
		border: 1px solid #d4d9e6;
		border-radius: 9px;
		font: inherit;
		font-size: 0.92rem;
		background: #fff;
		color: inherit;
		outline: none;
		transition:
			border-color 0.15s,
			box-shadow 0.15s;
	}

	input:focus {
		border-color: #5b6ee1;
		box-shadow: 0 0 0 3px rgba(91, 110, 225, 0.15);
	}

	input:disabled {
		background: #f1f3f8;
	}

	.btn {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		gap: 0.35rem;
		border: 1px solid transparent;
		border-radius: 9px;
		padding: 0.6rem 0.9rem;
		font: inherit;
		font-size: 0.9rem;
		font-weight: 600;
		cursor: pointer;
		text-decoration: none;
		transition:
			background 0.15s,
			border-color 0.15s,
			opacity 0.15s;
	}

	.btn.primary {
		background: #4f5fe7;
		color: #fff;
	}

	.btn.primary:hover:not(:disabled) {
		background: #3f4fd4;
	}

	.btn.ghost {
		background: #fff;
		border-color: #d4d9e6;
		color: #2a334d;
	}

	.btn.ghost:hover:not(:disabled) {
		background: #f2f4fa;
	}

	.btn:disabled {
		opacity: 0.55;
		cursor: default;
	}

	.small-btn {
		padding: 0.4rem 0.65rem;
		font-size: 0.8rem;
	}

	.link {
		color: #4f5fe7;
		font-size: 0.88rem;
		text-decoration: none;
	}

	.link:hover {
		text-decoration: underline;
	}

	.link-btn {
		border: none;
		background: none;
		padding: 0;
		color: #4f5fe7;
		font: inherit;
		font-size: 0.8rem;
		cursor: pointer;
	}

	.link-btn:disabled {
		opacity: 0.55;
		cursor: default;
	}

	.banner {
		margin: 0 0 0.75rem;
		padding: 0.6rem 0.85rem;
		border-radius: 9px;
		font-size: 0.88rem;
	}

	.banner.error {
		background: #fdecec;
		color: #a32424;
		border: 1px solid #f5c6c6;
	}

	.banner.success {
		background: #e9f8ef;
		color: #1c6b3b;
		border: 1px solid #bfe6cf;
	}

	.error {
		color: #b42318;
		font-size: 0.88rem;
	}

	.layout {
		display: grid;
		grid-template-columns: 310px minmax(0, 1fr);
		gap: 1rem;
		align-items: start;
	}

	.layout.with-board {
		grid-template-columns: 270px minmax(0, 1fr) minmax(300px, 380px);
	}

	.board-slot {
		min-width: 0;
	}

	.sidebar {
		display: flex;
		flex-direction: column;
		gap: 1rem;
		min-width: 0;
	}

	.room-head {
		display: flex;
		align-items: flex-start;
		justify-content: space-between;
		gap: 0.5rem;
		margin-bottom: 1rem;
	}

	.id-line {
		margin: 0.25rem 0 0;
		word-break: break-all;
	}

	.members,
	.users,
	.result-list {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 0.45rem;
	}

	.members li,
	.users li {
		display: flex;
		align-items: center;
		gap: 0.5rem;
		font-size: 0.88rem;
	}

	.avatar {
		width: 28px;
		height: 28px;
		flex: 0 0 28px;
		border-radius: 50%;
		background: #e3e8fb;
		color: #3f4fd4;
		display: inline-flex;
		align-items: center;
		justify-content: center;
		font-size: 0.78rem;
		font-weight: 700;
	}

	.member-name {
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}

	.users li {
		justify-content: space-between;
		gap: 0.6rem;
		padding-top: 0.35rem;
	}

	.user-info {
		display: flex;
		flex-direction: column;
		min-width: 0;
	}

	.tag {
		margin-left: auto;
		font-size: 0.68rem;
		text-transform: uppercase;
		letter-spacing: 0.04em;
		background: #eef1fb;
		color: #4f5fe7;
		border-radius: 999px;
		padding: 0.12rem 0.4rem;
	}

	.inline-form {
		display: flex;
		gap: 0.45rem;
		align-items: center;
	}

	.inline-form input {
		flex: 1;
		min-width: 0;
		padding: 0.45rem 0.6rem;
		font-size: 0.85rem;
	}

	.search-results {
		margin-top: 0.75rem;
	}

	.results-head {
		display: flex;
		align-items: center;
		justify-content: space-between;
		margin-bottom: 0.4rem;
	}

	.result-list li {
		border-top: 1px solid #edf0f6;
		padding-top: 0.45rem;
	}

	.result-list p {
		margin: 0 0 0.2rem;
		font-size: 0.85rem;
		word-break: break-word;
	}

	.chat-panel {
		display: flex;
		flex-direction: column;
		height: min(76vh, 760px);
		min-width: 0;
		padding: 0;
		overflow: hidden;
	}

	.chat-head {
		display: flex;
		justify-content: flex-end;
		padding: 0.5rem 0.75rem;
		border-bottom: 1px solid #e8ebf3;
	}

	.messages {
		flex: 1;
		overflow-y: auto;
		padding: 1rem;
		display: flex;
		flex-direction: column;
		gap: 0.7rem;
		background: #fafbff;
	}

	.empty {
		margin: auto;
		text-align: center;
		font-size: 0.9rem;
	}

	.message {
		max-width: 78%;
		align-self: flex-start;
		background: #fff;
		border: 1px solid #e1e5f0;
		border-radius: 12px 12px 12px 3px;
		padding: 0.55rem 0.75rem;
	}

	.message.own {
		align-self: flex-end;
		background: #4f5fe7;
		border-color: #4f5fe7;
		color: #fff;
		border-radius: 12px 12px 3px 12px;
	}

	.meta {
		display: flex;
		align-items: baseline;
		justify-content: space-between;
		gap: 0.75rem;
		margin-bottom: 0.2rem;
		font-size: 0.72rem;
	}

	.sender {
		font-weight: 700;
	}

	.time {
		opacity: 0.65;
		white-space: nowrap;
	}

	.message .text {
		margin: 0;
		font-size: 0.92rem;
		line-height: 1.4;
		white-space: pre-wrap;
		overflow-wrap: anywhere;
	}

	.chat-footer {
		border-top: 1px solid #e8ebf3;
		background: #fff;
	}

	.typing-indicator {
		margin: 0;
		padding: 0.4rem 0.85rem 0;
		font-size: 0.78rem;
	}

	.composer {
		display: flex;
		gap: 0.5rem;
		padding: 0.75rem;
		background: #fff;
	}

	.composer input {
		flex: 1;
		min-width: 0;
	}

	@media (max-width: 1200px) {
		.layout.with-board {
			grid-template-columns: 270px minmax(0, 1fr);
		}

		.with-board .sidebar {
			grid-row: 1 / span 2;
		}

		.with-board .board-slot,
		.with-board .chat-panel {
			grid-column: 2;
		}
	}

	@media (max-width: 860px) {
		.screen {
			padding: 1rem;
		}

		.layout,
		.layout.with-board {
			grid-template-columns: minmax(0, 1fr);
		}

		.with-board .sidebar {
			grid-row: auto;
		}

		.with-board .board-slot,
		.with-board .chat-panel {
			grid-column: 1;
		}

		.board-slot {
			order: -2;
		}

		.chat-panel {
			height: 62vh;
			order: -1;
		}

		.message {
			max-width: 90%;
		}
	}
</style>
