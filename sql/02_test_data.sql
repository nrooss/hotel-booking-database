-- Роли приложения
INSERT INTO public.app_roles (role_name, description)
VALUES
('hotel_admin', 'Полный доступ к системе'),
('hotel_manager', 'Управление бронированиями и номерами'),
('hotel_viewer', 'Просмотр информации');

-- Типы номеров
INSERT INTO public.room_types (type_name, description)
VALUES
('Standard', 'Стандартный номер'),
('Deluxe', 'Номер повышенной комфортности'),
('Suite', 'Люкс');

-- Тарифные планы
INSERT INTO public.rate_plans (plan_name, description, price_multiplier)
VALUES
('Standard Rate', 'Стандартный тариф', 1.00),
('Flexible Rate', 'Гибкий тариф с возможностью изменения', 1.20),
('Non-refundable', 'Невозвратный тариф', 0.85);

-- Услуги
INSERT INTO public.services (service_name, description, price)
VALUES
('Завтрак', 'Завтрак для гостей', 800),
('Трансфер', 'Трансфер из аэропорта', 1500),
('Прачечная', 'Услуги прачечной', 500),
('Дополнительная уборка', 'Уборка номера по запросу', 700),
('Парковка', 'Парковочное место', 400),
('SPA', 'Посещение SPA', 2000),
('Поздний выезд', 'Продление времени проживания', 1000),
('Мини-бар', 'Напитки и закуски', 600);