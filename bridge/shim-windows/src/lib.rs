//! Ersatz für die eine Windows-Typdefinition, die die Zeichendateien brauchen.
#[allow(non_snake_case)]
pub mod Foundation {
    pub mod Numerics {
        /// Affine Matrix in Direct2D-Schreibweise (Zeilenvektor).
        #[derive(Clone, Copy, Debug, PartialEq)]
        pub struct Matrix3x2 {
            pub M11: f32,
            pub M12: f32,
            pub M21: f32,
            pub M22: f32,
            pub M31: f32,
            pub M32: f32,
        }

        impl Matrix3x2 {
            pub const IDENTITY: Self = Self { M11: 1.0, M12: 0.0, M21: 0.0, M22: 1.0, M31: 0.0, M32: 0.0 };
        }

        /// `a * b`: erst `a`, dann `b`.
        impl std::ops::Mul for Matrix3x2 {
            type Output = Self;
            fn mul(self, b: Self) -> Self {
                let a = self;
                Self {
                    M11: a.M11 * b.M11 + a.M12 * b.M21,
                    M12: a.M11 * b.M12 + a.M12 * b.M22,
                    M21: a.M21 * b.M11 + a.M22 * b.M21,
                    M22: a.M21 * b.M12 + a.M22 * b.M22,
                    M31: a.M31 * b.M11 + a.M32 * b.M21 + b.M31,
                    M32: a.M31 * b.M12 + a.M32 * b.M22 + b.M32,
                }
            }
        }
    }
}

#[allow(non_snake_case)]
pub mod Win32 {
    /// Nur Platzhalter für die Prüfungen der eingebundenen Seiten.
    pub mod Foundation {
        #[derive(Clone, Copy, Debug, Default)]
        pub struct HWND;
        #[derive(Clone, Copy, Debug, Default)]
        pub struct RECT;
    }
    pub mod UI {
        pub mod Input {
            pub mod KeyboardAndMouse {
                #[derive(Clone, Copy, PartialEq, Eq)]
                #[allow(non_camel_case_types)]
                pub struct VIRTUAL_KEY(pub u16);
                pub const VK_BACK: VIRTUAL_KEY = VIRTUAL_KEY(8);
                pub const VK_DELETE: VIRTUAL_KEY = VIRTUAL_KEY(46);
                pub const VK_RETURN: VIRTUAL_KEY = VIRTUAL_KEY(13);
                pub const VK_ESCAPE: VIRTUAL_KEY = VIRTUAL_KEY(27);
                pub const VK_UP: VIRTUAL_KEY = VIRTUAL_KEY(38);
                pub const VK_DOWN: VIRTUAL_KEY = VIRTUAL_KEY(40);
                pub const VK_LEFT: VIRTUAL_KEY = VIRTUAL_KEY(37);
                pub const VK_RIGHT: VIRTUAL_KEY = VIRTUAL_KEY(39);
                pub const VK_HOME: VIRTUAL_KEY = VIRTUAL_KEY(36);
                pub const VK_END: VIRTUAL_KEY = VIRTUAL_KEY(35);
            }
        }
    }
}
