use lockbox_crypto::KEY_LEN;
use std::ops::Deref;
use zeroize::Zeroize;

pub(crate) struct SessionKey {
    key: Box<[u8; KEY_LEN]>,
    is_pinned_in_ram: bool,
}

impl SessionKey {
    pub(crate) fn new(vault_key: &[u8; KEY_LEN]) -> Self {
        let mut key = Box::new([0_u8; KEY_LEN]);
        key.copy_from_slice(vault_key);
        let is_pinned_in_ram = unsafe { libc::mlock(key.as_ptr().cast(), KEY_LEN) } == 0;
        Self {
            key,
            is_pinned_in_ram,
        }
    }
}

impl Deref for SessionKey {
    type Target = [u8; KEY_LEN];

    fn deref(&self) -> &Self::Target {
        &self.key
    }
}

impl Drop for SessionKey {
    fn drop(&mut self) {
        self.key.zeroize();
        if self.is_pinned_in_ram {
            unsafe { libc::munlock(self.key.as_ptr().cast(), KEY_LEN) };
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_support::TEST_KEY;

    #[test]
    fn holds_a_copy_of_the_vault_key() {
        let vault_key = TEST_KEY;
        let session = SessionKey::new(&vault_key);
        assert_eq!(*session, vault_key);
        assert_ne!(session.as_ptr(), vault_key.as_ptr());
    }
}
