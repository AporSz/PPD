# MPI (Message Passing Interface) Functions & Quirks Recap

## 1. Environment Setup & Lifecycle
Every MPI program follows a strict lifecycle within a communicator (by default, `MPI_COMM_WORLD`, which groups all initial processes):
* **`MPI_Init(&argc, &argv)`**: Must be the very first MPI function called. It initializes the MPI environment and takes pointers to `main`'s command-line arguments.
* **`MPI_Comm_size(comm, &size)`**: Reports the total number of processes participating in the communicator.
* **`MPI_Comm_rank(comm, &rank)`**: Returns the unique ID (`0` to `size - 1`) of the calling process.
* **`MPI_Finalize()`**: Must be the last MPI function called. It cleans up allocated MPI resources. Standard C/C++ code can execute after it, but no further MPI calls are allowed.
* **`MPI_Abort(comm, errorcode)`**: Immediately terminates all processes in the communicator.

### Example
```c
int rank, size;
int rc = MPI_Init(&argc, &argv);
if (rc != MPI_SUCCESS) {
    MPI_Abort(MPI_COMM_WORLD, rc); // Force quit on init error
}
MPI_Comm_size(MPI_COMM_WORLD, &size);
MPI_Comm_rank(MPI_COMM_WORLD, &rank);

/* ... parallel work ... */

MPI_Finalize();
```

### Quirks & Gotchas
* **Error Handling:** By default, an error causes all processes to abort, though functions return an integer error code (`MPI_SUCCESS` when successful) that can be checked if default error handlers are overridden.
* **Execution:** The MPI standard does not dictate how programs are launched; it relies on implementation-specific wrappers like `mpirun` or `mpiexec`.

---

## 2. Point-to-Point Communication (Blocking) & Send Modes
Data is described as a triple: `(buffer_address, count, datatype)`, accompanied by a destination/source rank, an integer `tag`, and a communicator.

* **`MPI_Send` / `MPI_Ssend` / `MPI_Bsend` / `MPI_Rsend`**: Send data to `dest`.
* **`MPI_Recv`**: Blocks until a matching message arrives (supports wildcards `MPI_ANY_SOURCE` and `MPI_ANY_TAG`).
* **`MPI_Get_count`**: Inspects `MPI_Status` (alongside `status.MPI_SOURCE` and `status.MPI_TAG`) to find how many elements were actually received.
* **`MPI_Sendrecv`**: Simultaneously sends a message and posts a receive in a single blocking call, blocking until both the send buffer is free for reuse and the receive buffer is populated.

### Examples

**Blocking Send, Receive, & Status Check:**
```c
int send_val = 42, recv_val, count;
MPI_Status status;

if (rank == 0) {
    // Identical syntax for MPI_Ssend, MPI_Bsend, and MPI_Rsend
    MPI_Send(&send_val, 1, MPI_INT, 1, 10, MPI_COMM_WORLD);
    MPI_Recv(&recv_val, 1, MPI_INT, 1, 20, MPI_COMM_WORLD, &status);
} else if (rank == 1) {
    MPI_Recv(&recv_val, 1, MPI_INT, 0, 10, MPI_COMM_WORLD, &status);
    MPI_Send(&send_val, 1, MPI_INT, 0, 20, MPI_COMM_WORLD);
    MPI_Get_count(&status, MPI_INT, &count); // Check exact element count
}
```

**Combined Send/Receive:**
```c
// Safely exchanges data with 'partner_rank' without manual send/recv ordering
MPI_Sendrecv(&send_val, 1, MPI_INT, partner_rank, 10,
             &recv_val, 1, MPI_INT, partner_rank, 10,
             MPI_COMM_WORLD, &status);
```

### Send Mode Differences & Quirks

| Mode | Blocking Call | Non-Blocking Call | Behavior & Quirks |
| :--- | :--- | :--- | :--- |
| **Standard** | `MPI_Send` | `MPI_Isend` | MPI decides whether to buffer the data or wait for a matching receive. |
| **Synchronous** | `MPI_Ssend` | `MPI_Issend` | Will not complete until a matching receive is posted and begins receiving data. Predictable and safe; ideal for debugging buffer-dependent deadlocks. |
| **Buffered** | `MPI_Bsend` | `MPI_Ibsend` | Copies data to a buffer and returns immediately regardless of the receiver. **Quirk:** Requires the user to manually allocate buffer space via `MPI_Buffer_attach()`, and causes a buffer overflow error (rather than deadlock) if space runs out. |
| **Ready** | `MPI_Rsend` | `MPI_Irsend` | Completes immediately, **only** valid if the matching receive has *already* been posted. **Quirk:** If the receive isn't posted yet, behavior is undefined. |

### General Point-to-Point Quirks
* **What "Completion" Means for `MPI_Send`:** `MPI_Send` returning does **not** mean the receiver has received the data. It only means the send buffer is safe to overwrite because the data has either been copied to a local system buffer or transferred directly.
* **Unsafe Code & Buffering Deadlocks:** If Process 0 and Process 1 both call `MPI_Send` before calling `MPI_Recv`, the code is **unsafe**. It only succeeds if the system happens to have enough internal buffer space to hold the outgoing messages. As message sizes grow, system buffers fill up and the program deadlocks. Always pair sends and receives in opposite orders (e.g., Rank 0 sends then receives; Rank 1 receives then sends) or use `MPI_Sendrecv`.
* **Buffer Sizing:** Receiving *fewer* elements than `count` in `MPI_Recv` is valid, but receiving *more* elements than `count` triggers an error.
* **Lack of Fairness & Determinism:** MPI does not guarantee fairness. If Task 0 and Task 1 both send matching messages to Task 2, one may starve while the other completes, and arrival order across different senders is non-deterministic.

---

## 3. Non-Blocking Communication & Probing
Non-blocking operations decouple starting a transfer from completing it, allowing computation to overlap with communication and preventing deadlocks.

* **`MPI_Isend` / `MPI_Issend` / `MPI_Ibsend` / `MPI_Irsend`**: Initiates a non-blocking send and outputs an `MPI_Request` handle.
* **`MPI_Irecv`**: Initiates a non-blocking receive and outputs an `MPI_Request` handle.
* **`MPI_Wait(&request, &status)`**: Blocks until the specific operation tied to `request` completes.
* **`MPI_Test(&request, &flag, &status)`**: Non-blocking check that returns immediately, setting `flag = true` if complete (and populating `status`).
* **`MPI_Probe(source, tag, comm, &status)` / `MPI_Iprobe(..., &flag, &status)`**: Inspects an incoming message's metadata (`MPI_Status`) *before* actually receiving it, allowing you to dynamically allocate a buffer of the exact required size.

### Examples

**Non-Blocking Send/Receive + Wait/Test:**
```c
MPI_Request req;
MPI_Status status;
int flag = 0;

// Identical syntax for MPI_Issend, MPI_Ibsend, and MPI_Irsend
MPI_Isend(s_buf, 100, MPI_DOUBLE, 1, 10, MPI_COMM_WORLD, &req);
MPI_Irecv(r_buf, 100, MPI_DOUBLE, 1, 22, MPI_COMM_WORLD, &req);

/* ... do independent computation while transfer happens ... */

MPI_Test(&req, &flag, &status); // Non-blocking check (sets flag = 1 if done)
MPI_Wait(&req, &status);        // Blocks until transfer is guaranteed complete
```

**Pre-Receive Probing for Dynamic Sizes:**
```c
MPI_Status status;
int count;

// Blocks until a matching message arrives (MPI_Iprobe adds an &flag argument)
MPI_Probe(0, tag, MPI_COMM_WORLD, &status);
MPI_Get_count(&status, MPI_CHAR, &count);

char *buf = malloc(count * sizeof(char));
MPI_Recv(buf, count, MPI_CHAR, 0, tag, MPI_COMM_WORLD, MPI_STATUS_IGNORE);
```

### Quirks & Gotchas
* **Buffer Lockout:** Between calling `MPI_Isend` and its corresponding `MPI_Wait`/`MPI_Test` completion, you **must not modify** the send buffer. Between `MPI_Irecv` and completion, you **must not read or access** the receive buffer.
* **Mixing Modes:** Blocking sends can safely match non-blocking receives and vice versa.

---

## 4. Collective Operations
Collective routines involve **all** processes within a communicator simultaneously and are often faster and cleaner than manual point-to-point loops:
* **`MPI_Barrier(comm)`**: Blocks every process until all processes in the communicator reach the barrier.
* **`MPI_Bcast(&buf, count, datatype, root, comm)`**: Copies data from the `root` process's buffer to all other processes in the communicator.
* **`MPI_Scatter(sendbuf, sendcnt, sendtype, recvbuf, recvcnt, recvtype, root, comm)`**: Splits an array from `root` into equal chunks and distributes one chunk to each process.
* **`MPI_Gather(sendbuf, sendcnt, sendtype, recvbuf, recvcnt, recvtype, root, comm)`**: Collects equal chunks from every process and concatenates them in rank order into `root`'s `recvbuf`.
* **`MPI_Reduce(sendbuf, recvbuf, count, datatype, op, root, comm)`**: Applies a reduction operation (e.g., `MPI_SUM`) across all processes' `sendbuf` values and places the final result into `root`'s `recvbuf`.

### Example
```c
int root = 0, n, local_val, total_sum;
int full_array[4], chunk;

MPI_Barrier(MPI_COMM_WORLD); // Synchronize all processes

MPI_Bcast(&n, 1, MPI_INT, root, MPI_COMM_WORLD); // Root shares 'n' with everyone

// Scatter 1 int per process from root; Gather 1 int per process back to root
// (MPI_Gather has the exact same argument signature as MPI_Scatter)
MPI_Scatter(full_array, 1, MPI_INT, &chunk, 1, MPI_INT, root, MPI_COMM_WORLD);
MPI_Gather(&chunk, 1, MPI_INT, full_array, 1, MPI_INT, root, MPI_COMM_WORLD);

// Sum 'local_val' from all processes into 'total_sum' on root
MPI_Reduce(&local_val, &total_sum, 1, MPI_INT, MPI_SUM, root, MPI_COMM_WORLD);
```

### Quirks & Gotchas
* **Implicit Synchronization:** Every process in the communicator *must* call the collective operation with identical `count`, `datatype`, `op`, `root`, and `comm` arguments.
* **Deadlock with Point-to-Point:** Because collectives imply synchronization, placing blocking point-to-point calls asymmetrically around a collective (e.g., Rank 1 calls `MPI_Recv(0)` before `MPI_Bcast`, while Rank 0 calls `MPI_Bcast` before `MPI_Send(1)`) will cause a deadlock.

---

## 5. Timing & Appropriate Use Cases
* **`MPI_Wtime()`**: Returns elapsed wall-clock time in seconds as a `double` (useful for benchmarking message latency/ping-pong tests).
* **When to use MPI:** High-performance, portable parallel computing across distributed, shared, or hybrid memory architectures where you manage per-processor memory.
* **When *not* to use MPI:** Applications requiring built-in fault tolerance or general-purpose distributed computing.

### Example
```c
double start = MPI_Wtime();
/* ... code or message exchange to benchmark ... */
double elapsed = MPI_Wtime() - start;
```