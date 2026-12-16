use parking_lot::RwLock;
use std::collections::HashMap;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

/// Thread-safe handle registry backed by `parking_lot::RwLock` and monotonically
/// increasing positive non-zero `i64` generation IDs.
pub struct HandleRegistry<T> {
    next_id: AtomicI64,
    entries: RwLock<HashMap<i64, Arc<T>>>,
}

impl<T> Default for HandleRegistry<T> {
    fn default() -> Self {
        Self::new()
    }
}

impl<T> HandleRegistry<T> {
    pub fn new() -> Self {
        Self {
            next_id: AtomicI64::new(1),
            entries: RwLock::new(HashMap::new()),
        }
    }

    /// Inserts an object and returns its unique positive non-zero handle ID.
    pub fn insert(&self, value: T) -> i64 {
        let id = self.next_id.fetch_add(1, Ordering::Relaxed);
        debug_assert!(id > 0, "handle ID must be positive non-zero");
        self.entries.write().insert(id, Arc::new(value));
        id
    }

    /// Looks up a handle ID. Returns `None` for non-positive or unknown/removed IDs.
    pub fn get(&self, handle: i64) -> Option<Arc<T>> {
        if handle <= 0 {
            return None;
        }
        self.entries.read().get(&handle).cloned()
    }

    /// Removes and returns the handle entry if present. Double-remove is a safe no-op.
    pub fn remove(&self, handle: i64) -> Option<Arc<T>> {
        if handle <= 0 {
            return None;
        }
        self.entries.write().remove(&handle)
    }

    /// Returns the number of currently active handles.
    pub fn len(&self) -> usize {
        self.entries.read().len()
    }

    #[allow(dead_code)]
    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }
}
